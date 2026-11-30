import SwiftUI
import AppKit

@MainActor
final class Store: ObservableObject {
    @Published var items: [CleanItem] = []
    @Published var scanning = false
    @Published var scanningFiles = false
    @Published var cleaning = false
    @Published var cleaningTitle = ""
    @Published var freeBytes: Int64 = 0
    @Published var totalBytes: Int64 = 0
    @Published var lastResult: String?

    @AppStorage("days") var days = 30
    /// Also look for big files in Desktop, Documents and Movies (macOS asks once per folder, or never with Full Disk Access).
    @AppStorage("scanPersonal") var scanPersonal = false

    var bigFileFolders: [String] {
        ["Downloads"] + (scanPersonal ? ["Desktop", "Documents", "Movies"] : [])
    }
    @AppStorage("roots") var rootsText = ["Downloads", "Work", "Projects", "Developer"]
        .map { Shell.home + "/" + $0 }.joined(separator: "\n")

    var roots: [String] {
        get { rootsText.split(separator: "\n").map(String.init) }
        set { rootsText = newValue.joined(separator: "\n"); objectWillChange.send() }
    }

    // ------------------------------------------------ derived

    /// Present items, hiding the ones that are already empty (nothing to gain from them).
    func visible(_ sec: Sec) -> [CleanItem] {
        items.filter { $0.section == sec && $0.present && ($0.bytes ?? 1) >= 1_048_576 || $0.section == sec && $0.status != .idle }
    }
    var selectedItems: [CleanItem] { items.filter { $0.present && $0.selected && $0.action.isSelectable } }
    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + ($1.bytes ?? 0) } }

    func setSelected(_ id: String, _ on: Bool) {
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].selected = on }
    }
    func setSection(_ sec: Sec, _ on: Bool) {
        for i in items.indices where items[i].section == sec && items[i].action.isSelectable {
            items[i].selected = on
        }
    }
    func selectRecommended() {
        for i in items.indices { items[i].selected = Catalog.defaultSelected(items[i]) }
    }

    // ------------------------------------------------ permissions

    /// True when the app has Full Disk Access (then macOS never asks about single folders).
    nonisolated static var hasFullDiskAccess: Bool {
        let probe = Shell.home + "/Library/Application Support/com.apple.TCC/TCC.db"
        return FileManager.default.isReadableFile(atPath: probe)
            && (try? FileHandle(forReadingFrom: URL(fileURLWithPath: probe)))?.readData(ofLength: 1).isEmpty == false
    }

    static func openFullDiskAccessSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }

    // ------------------------------------------------ scan

    func refreshDisk() {
        let url = URL(fileURLWithPath: Shell.home)
        if let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]) {
            freeBytes = v.volumeAvailableCapacityForImportantUsage ?? 0
            totalBytes = Int64(v.volumeTotalCapacity ?? 0)
        }
    }

    func scan() async {
        guard !scanning else { return }
        scanning = true
        scanningFiles = true
        refreshDisk()
        var fresh = Catalog.fixed()
        for i in fresh.indices { fresh[i].present = false }
        items = fresh

        // the fast part: every known cache, measured in parallel; each row shows up as soon as it's measured
        await withTaskGroup(of: (String, Measure).self) { group in
            for item in fresh { group.addTask { (item.id, Store.measure(item)) } }
            for await (id, m) in group {
                guard let i = items.firstIndex(where: { $0.id == id }) else { continue }
                items[i].present = m.present
                items[i].bytes = m.bytes
                items[i].note = m.note
                items[i].selected = m.present && Catalog.defaultSelected(items[i]) && (m.bytes ?? 1) > 0
            }
        }
        scanning = false

        // the slow part: walking your project folders and big files
        let days = self.days, roots = self.roots
        async let projects = Task.detached { Store.scanProjects(days: days, roots: roots) }.value
        let folders = bigFileFolders.map { Shell.home + "/" + $0 }
        async let bigFiles = Task.detached { Store.scanBigFiles(folders) }.value
        items += await projects
        items += await bigFiles
        scanningFiles = false
    }

    struct Measure: Sendable { var present: Bool; var bytes: Int64?; var note: String? }

    nonisolated static func measure(_ item: CleanItem) -> Measure {
        switch item.action {
        case .clearDir(let p), .revealOnly(let p):
            guard Shell.exists(p) else { return Measure(present: false) }
            return Measure(present: true, bytes: Shell.du(p))

        case .emptyTrash:
            let b = Shell.du(Shell.home + "/.Trash")
            return Measure(present: true, bytes: b, note: b == nil ? "يحتاج صلاحية لقراءة الحجم" : nil)

        case .docker:
            guard Shell.has("docker"), Shell.run(["docker", "info"]).code == 0 else {
                return Measure(present: Shell.has("docker"), bytes: nil, note: "Docker مو شغال")
            }
            let out = Shell.run(["docker", "system", "df", "--format", "{{.Type}}|{{.Reclaimable}}"]).out
            var total: Int64 = 0
            for line in out.split(separator: "\n") where line.hasPrefix("Build Cache") {
                total += parseDockerSize(String(line.split(separator: "|").last ?? ""))
            }
            return Measure(present: true, bytes: total)

        case .tool(let cmd):
            guard Shell.has(cmd[0]) else { return Measure(present: false) }
            switch item.id {
            case "sims":
                let out = Shell.run(["xcrun", "simctl", "list", "devices", "unavailable"]).out
                let n = out.split(separator: "\n").filter { $0.contains("(unavailable") }.count
                return Measure(present: n > 0, bytes: nil, note: "\(n) جهاز")
            case "brew":
                let cache = Shell.run(["brew", "--cache"]).out.trimmingCharacters(in: .whitespacesAndNewlines)
                return Measure(present: true, bytes: cache.isEmpty ? nil : Shell.du(cache))
            case "pnpm":
                let store = Shell.run(["pnpm", "store", "path"]).out.trimmingCharacters(in: .whitespacesAndNewlines)
                return Measure(present: true, bytes: nil,
                               note: store.isEmpty ? nil : "المخزن كامل \(human(Shell.du(store) ?? 0))")
            default:
                let b = item.sizePath.flatMap { Shell.du($0) }
                return Measure(present: true, bytes: b ?? 0)
            }

        case .deleteDir(let p), .trashItem(let p):
            return Measure(present: Shell.exists(p), bytes: item.bytes)
        }
    }

    nonisolated static func parseDockerSize(_ s: String) -> Int64 {
        // "1.234GB (45%)" -> bytes
        let token = s.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? ""
        let units: [(String, Double)] = [("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("kB", 1e3), ("KB", 1e3), ("B", 1)]
        for (u, mult) in units where token.hasSuffix(u) {
            return Int64((Double(token.dropLast(u.count)) ?? 0) * mult)
        }
        return 0
    }

    nonisolated static func scanProjects(days: Int, roots: [String]) -> [CleanItem] {
        let out = Shell.bash(Catalog.projectScanScript, [String(days)] + roots).out
        return out.split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\t", maxSplits: 2).map(String.init)
            guard f.count == 3, let kb = Int64(f[0]) else { return nil }
            return Catalog.projectItem(kb: kb, dir: f[1], project: f[2])
        }
    }

    nonisolated static func scanBigFiles(_ folders: [String]) -> [CleanItem] {
        let out = Shell.bash(Catalog.bigFilesScript, folders).out
        var seen = Set<String>()
        return out.split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard f.count == 2, let b = Int64(f[0]), seen.insert(f[1]).inserted else { return nil }
            return Catalog.bigFileItem(bytes: b, path: f[1])
        }
    }

    // ------------------------------------------------ clean

    func clean() async {
        let todo = selectedItems
        guard !todo.isEmpty, !cleaning else { return }
        cleaning = true
        lastResult = nil
        refreshDisk()
        let freeBefore = freeBytes
        var trashed: Int64 = 0
        var failed = 0
        let roots = self.roots

        for item in todo {
            guard let i = items.firstIndex(where: { $0.id == item.id }) else { continue }
            cleaningTitle = item.title
            items[i].status = .working
            let result = await Task.detached { Store.perform(item, roots: roots) }.value
            guard let j = items.firstIndex(where: { $0.id == item.id }) else { continue }
            items[j].status = result
            items[j].selected = false
            if case .failed = result { failed += 1 }
            if case .trashItem = item.action, case .done = result { trashed += item.bytes ?? 0 }
        }

        refreshDisk()
        let freed = max(0, freeBytes - freeBefore)
        var msg = "تم! وفّرت \(human(freed))"
        if trashed > 0 { msg += " — و\(human(trashed)) في سلة المهملات (فرّغها عشان تتوفر)" }
        if failed > 0 { msg += " — \(failed) عنصر ما انحذف" }
        lastResult = msg
        cleaning = false
        cleaningTitle = ""

        // re-measure the fixed items so the sizes are current
        for k in items.indices where !items[k].id.contains(":") {
            let m = await Task.detached { [item = items[k]] in Store.measure(item) }.value
            items[k].bytes = m.bytes
            items[k].note = m.note
        }
        items.removeAll { $0.id.contains(":") && !Shell.exists($0.action.path ?? "") }
    }

    /// Allowed places for each kind of delete — same rules as the script.
    nonisolated static let cacheRoots = ["/Library/Caches/", "/Library/Developer/", "/.cache/", "/.npm/"]
        .map { Shell.home + $0 }
    nonisolated static let cacheExact = ["/Library/Logs", "/.gradle/caches"].map { Shell.home + $0 }

    nonisolated static func perform(_ item: CleanItem, roots: [String]) -> Status {
        let fm = FileManager.default
        switch item.action {
        case .clearDir(let dir):
            let allowed = cacheExact.contains(dir)
                || cacheRoots.contains { dir.hasPrefix($0) && dir.count > $0.count && !dir.contains("/../") }
            guard allowed else {
                return .failed("المسار خارج مجلدات الكاش المسموحة")
            }
            let before = Shell.du(dir) ?? 0
            let kids = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
            for k in kids { try? fm.removeItem(atPath: dir + "/" + k) }
            let after = Shell.du(dir) ?? 0
            return .done("انمسح \(human(max(0, before - after)))")

        case .tool(let cmd):
            let r = Shell.run(cmd)
            return r.code == 0 ? .done("تم") : .failed("الأمر رجع خطأ")

        case .docker:
            Shell.run(["docker", "builder", "prune", "-af"])
            Shell.run(["docker", "image", "prune", "-f"])
            return .done("تم")

        case .deleteDir(let dir):
            let base = (dir as NSString).lastPathComponent
            let inRoot = roots.contains { dir.hasPrefix($0 + "/") }
            guard inRoot, (Catalog.artifactNames + ["build"]).contains(base) else {
                return .failed("ما هو مجلد بناء معروف داخل مجلدات مشاريعك")
            }
            do { try fm.removeItem(atPath: dir); return .done("انحذف") }
            catch { return .failed(error.localizedDescription) }

        case .trashItem(let path):
            guard path.hasPrefix(Shell.home + "/") else { return .failed("خارج مجلدك") }
            do { try fm.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil); return .done("في السلة") }
            catch { return .failed(error.localizedDescription) }

        case .emptyTrash:
            let r = Shell.run(["osascript", "-e", "tell application \"Finder\" to empty trash"])
            return r.code == 0 ? .done("انفرغت") : .failed("Finder رفض — أعط الصلاحية أو فرّغها يدوياً")

        case .revealOnly:
            return .idle
        }
    }
}
