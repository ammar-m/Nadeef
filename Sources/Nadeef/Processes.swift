import SwiftUI
import AppKit

enum ProcKind: String, CaseIterable, Identifiable {
    case all, apps, dev, background, system
    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: "الكل"
        case .apps: "التطبيقات"
        case .dev: "أدوات المطورين"
        case .background: "خلفية"
        case .system: "النظام"
        }
    }
    var color: Color {
        switch self {
        case .all: .secondary
        case .apps: .pink
        case .dev: .orange
        case .background: .blue
        case .system: .gray
        }
    }
}

enum ProcSort: String, CaseIterable, Identifiable {
    case memory, cpu, name
    var id: String { rawValue }
    var label: String {
        switch self {
        case .memory: "الرام"
        case .cpu: "المعالج"
        case .name: "الاسم"
        }
    }
}

struct ProcGroup: Identifiable {
    let id: String
    var name: String
    var detail: String           // path or command line
    var kind: ProcKind
    var lang: Lang
    var pids: [Int32]
    var cpu: Double              // percent of one core (can pass 100 on several cores)
    var mem: Int64               // bytes
    var appBundle: String?
    var exePath: String
    var isMine: Bool             // runs as you, so it can be closed
    var isSelf = false
    var selected = false
    var status: Status = .idle

    var canClose: Bool { isMine && !isSelf && kind != .system }
}

struct SystemStats {
    var cpuUsed: Double = 0        // 0...100 of the whole machine
    var memTotal: Int64 = Int64(ProcessInfo.processInfo.physicalMemory)
    var memUsed: Int64 = 0
    var memCompressed: Int64 = 0
    var swapUsed: Int64 = 0
    var processCount = 0
    var cores = ProcessInfo.processInfo.activeProcessorCount

    var pressure: (String, Color) {
        let free = Double(memTotal - memUsed) / Double(max(memTotal, 1))
        if swapUsed > 4_000_000_000 || free < 0.03 && memCompressed > memTotal / 3 {
            return ("ضغط عالي على الرام — سكّر برامج كبيرة", .red)
        }
        if memCompressed > memTotal / 4 || swapUsed > 1_000_000_000 { return ("الرام مشغول بس ماشي", .orange) }
        return ("الرام مرتاح", .green)
    }
}

@MainActor
final class ProcStore: ObservableObject {
    @Published var groups: [ProcGroup] = []
    @Published var stats = SystemStats()
    @Published var loading = false
    @Published var busy = false
    @Published var lastResult: String?
    @AppStorage("groupByApp") var groupByApp = true

    var selected: [ProcGroup] { groups.filter { $0.selected && $0.canClose } }

    func setSelected(_ id: String, _ on: Bool) {
        if let i = groups.firstIndex(where: { $0.id == id }) { groups[i].selected = on }
    }
    func deselectAll() { for i in groups.indices { groups[i].selected = false } }

    func refresh() async {
        guard !loading, !busy else { return }
        loading = true
        let grouped = groupByApp
        let (fresh, st) = await Task.detached { ProcStore.sample(groupByApp: grouped) }.value
        let keep = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, ($0.selected, $0.status)) })
        groups = fresh.map { g in
            var g = g
            if let k = keep[g.id] { g.selected = k.0; if case .failed = k.1 { g.status = k.1 } }
            return g
        }
        stats = st
        loading = false
    }

    func close(_ list: [ProcGroup], force: Bool) async {
        guard !list.isEmpty, !busy else { return }
        busy = true
        lastResult = nil
        var ok = 0, failed = 0
        for g in list {
            if let i = groups.firstIndex(where: { $0.id == g.id }) { groups[i].status = .working }
            let r = await ProcStore.quit(g, force: force)
            if let j = groups.firstIndex(where: { $0.id == g.id }) { groups[j].status = r; groups[j].selected = false }
            if case .done = r { ok += 1 } else { failed += 1 }
        }
        lastResult = "انقفل \(ok)" + (failed > 0 ? " — \(failed) ما انقفل (ممكن ينتظر تحفظ شغلك)" : "")
        busy = false
        await refresh()
    }

    /// Apps get the normal "Quit" (they may ask to save); everything else gets SIGTERM, then SIGKILL.
    static func quit(_ g: ProcGroup, force: Bool) async -> Status {
        let apps = g.pids.compactMap { NSRunningApplication(processIdentifier: $0) }
            .filter { $0.activationPolicy == .regular || $0.activationPolicy == .accessory }
        if !apps.isEmpty && !force {
            apps.forEach { $0.terminate() }
            for _ in 0..<40 {
                if apps.allSatisfy(\.isTerminated) { return .done("انقفل") }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            return .failed("ما انقفل — يمكن يسألك تحفظ")
        }
        return await Task.detached {
            if force { g.pids.forEach { kill($0, SIGKILL) }; usleep(300_000) }
            else {
                g.pids.forEach { kill($0, SIGTERM) }
                for _ in 0..<30 where g.pids.contains(where: { kill($0, 0) == 0 }) { usleep(100_000) }
                g.pids.filter { kill($0, 0) == 0 }.forEach { kill($0, SIGKILL) }
                usleep(200_000)
            }
            return g.pids.contains(where: { kill($0, 0) == 0 }) ? .failed("ما رضى ينقفل") : .done(force ? "انقفل بالقوة" : "انقفل")
        }.value
    }

    // ------------------------------------------------ sampling (off the main thread)

    nonisolated static func sample(groupByApp: Bool) -> ([ProcGroup], SystemStats) {
        // two samples one second apart: the second one has real CPU numbers
        let top = Shell.run(["top", "-l", "2", "-s", "1", "-stats", "pid,cpu,mem,uid", "-o", "mem"]).out
        let lines = top.components(separatedBy: "\n")
        guard let start = lines.lastIndex(where: { $0.hasPrefix("PID") }) else { return ([], SystemStats()) }

        var st = SystemStats()
        for l in lines[..<start].reversed() {
            if l.hasPrefix("CPU usage:"), st.cpuUsed == 0, let idle = number(before: "% idle", in: l) {
                st.cpuUsed = max(0, 100 - idle)
            }
            if l.hasPrefix("Processes:"), st.processCount == 0 {
                st.processCount = Int(l.split(separator: " ").dropFirst().first ?? "") ?? 0
            }
            if l.hasPrefix("PhysMem:"), st.memUsed == 0 {
                // "PhysMem: 15G used (4017M wired, 6893M compressor), 216M unused."
                let parts = l.replacingOccurrences(of: "PhysMem:", with: "").split(separator: " ")
                if let u = parts.first { st.memUsed = bytes(String(u)) }
                if let i = parts.firstIndex(where: { $0.hasPrefix("compressor") }), i > 0 {
                    st.memCompressed = bytes(String(parts[i - 1]))
                }
            }
        }
        let swap = Shell.run(["sysctl", "-n", "vm.swapusage"]).out    // "total = 2048.00M  used = 1290.50M ..."
        if let r = swap.range(of: "used = ") {
            st.swapUsed = bytes(String(swap[r.upperBound...].split(separator: " ").first ?? ""))
        }

        struct P { var pid: Int32; var cpu: Double; var mem: Int64; var uid: Int }
        var procs: [P] = []
        for l in lines[(start + 1)...] {
            let f = l.split(separator: " ", omittingEmptySubsequences: true)
            guard f.count >= 4, let pid = Int32(f[0]), let cpu = Double(f[1]), let uid = Int(f[3]) else { continue }
            procs.append(P(pid: pid, cpu: cpu, mem: bytes(String(f[2])), uid: uid))
        }

        // full paths and command lines in one go each
        var paths: [Int32: String] = [:], argsMap: [Int32: String] = [:]
        for l in Shell.run(["ps", "-axo", "pid=,comm="]).out.split(separator: "\n") {
            let t = l.drop(while: { $0 == " " })
            guard let sp = t.firstIndex(of: " "), let pid = Int32(t[..<sp]) else { continue }
            paths[pid] = String(t[t.index(after: sp)...])
        }
        for l in Shell.run(["ps", "-axo", "pid=,args="]).out.split(separator: "\n") {
            let t = l.drop(while: { $0 == " " })
            guard let sp = t.firstIndex(of: " "), let pid = Int32(t[..<sp]) else { continue }
            argsMap[pid] = String(t[t.index(after: sp)...])
        }

        let me = Int(getuid())
        let myPid = ProcessInfo.processInfo.processIdentifier
        var groups: [String: ProcGroup] = [:]
        for p in procs {
            let exe = paths[p.pid] ?? (p.pid == 0 ? "kernel_task" : "?")
            let args = argsMap[p.pid] ?? exe
            let bundle = PortStore.appBundle(of: exe)
            let systemPath = exe.hasPrefix("/System/") || exe.hasPrefix("/usr/libexec/") || exe.hasPrefix("/usr/sbin/")
                || exe.hasPrefix("/sbin/") || exe.hasPrefix("/usr/bin/") && !exe.hasSuffix("/python3") || exe == "kernel_task"
                || exe.hasPrefix("/Library/Apple/")
            let (lang, fw) = PortStore.detect(exe: exe, args: args, bundle: bundle)
            let kind: ProcKind =
                p.uid != me || systemPath ? .system :
                bundle != nil && !(bundle!.hasPrefix("/Library/")) ? .apps :
                [.node, .python, .ruby, .java, .php, .go, .dotnet, .rust, .postgres, .mysql, .redis, .mongo, .docker, .nginx]
                    .contains(lang) ? .dev : .background
            let exeName = (exe as NSString).lastPathComponent

            let key: String
            let name: String
            if groupByApp, let bundle {
                key = "app:" + bundle
                name = FileManager.default.displayName(atPath: bundle).replacingOccurrences(of: ".app", with: "")
            } else {
                key = "pid:\(p.pid)"
                if bundle != nil {
                    name = exeName
                } else if kind == .dev, let fw { name = "\(exeName) — \(fw)" } else { name = exeName }
            }
            if var g = groups[key] {
                g.pids.append(p.pid); g.cpu += p.cpu; g.mem += p.mem
                if p.pid == myPid { g.isSelf = true }
                groups[key] = g
            } else {
                groups[key] = ProcGroup(id: key, name: name,
                                        detail: groupByApp && bundle != nil ? tilde(bundle!) : tilde(args),
                                        kind: kind, lang: kind == .system ? .system : (bundle != nil ? .app : lang),
                                        pids: [p.pid], cpu: p.cpu, mem: p.mem,
                                        appBundle: bundle, exePath: exe, isMine: p.uid == me, isSelf: p.pid == myPid)
            }
        }
        return (Array(groups.values), st)
    }

    nonisolated static func number(before suffix: String, in s: String) -> Double? {
        guard let r = s.range(of: suffix) else { return nil }
        let head = s[..<r.lowerBound]
        let token = head.split(separator: " ").last ?? ""
        return Double(token)
    }

    /// "645M", "1879M+", "2G", "512K", "100B" -> bytes
    nonisolated static func bytes(_ raw: String) -> Int64 {
        var s = raw.trimmingCharacters(in: CharacterSet(charactersIn: "+-., "))
        guard let unit = s.last else { return 0 }
        let mult: Double
        switch unit {
        case "B": mult = 1
        case "K": mult = 1024
        case "M": mult = 1_048_576
        case "G": mult = 1_073_741_824
        case "T": mult = 1_099_511_627_776
        default: return Int64(Double(s) ?? 0)
        }
        s.removeLast()
        return Int64((Double(s) ?? 0) * mult)
    }
}
