import SwiftUI
import AppKit

// ------------------------------------------------ models

enum Lang: String {
    case node, python, ruby, java, php, go, dotnet, rust, postgres, mysql, redis, mongo, docker, nginx, app, system, other

    var label: String {
        switch self {
        case .node: "JavaScript / Node"
        case .python: "Python"
        case .ruby: "Ruby"
        case .java: "Java / Kotlin"
        case .php: "PHP"
        case .go: "Go"
        case .dotnet: ".NET"
        case .rust: "Rust"
        case .postgres: "PostgreSQL"
        case .mysql: "MySQL"
        case .redis: "Redis"
        case .mongo: "MongoDB"
        case .docker: "Docker"
        case .nginx: "Nginx"
        case .app: "تطبيق"
        case .system: "نظام macOS"
        case .other: "برنامج"
        }
    }
    var color: Color {
        switch self {
        case .node: .yellow
        case .python: .blue
        case .ruby: .red
        case .java: .orange
        case .php: .indigo
        case .go: .cyan
        case .dotnet: .purple
        case .rust: .brown
        case .postgres, .mysql, .mongo, .redis: .teal
        case .docker: .blue
        case .nginx: .green
        case .app: .pink
        case .system: .gray
        case .other: .secondary
        }
    }
    var icon: String {
        switch self {
        case .node: "curlybraces"
        case .python: "chevron.left.forwardslash.chevron.right"
        case .ruby: "diamond"
        case .java: "cup.and.saucer"
        case .php: "chevron.left.forwardslash.chevron.right"
        case .go, .rust, .dotnet: "gearshape.2"
        case .postgres, .mysql, .mongo, .redis: "cylinder.split.1x2"
        case .docker: "cube.box"
        case .nginx: "server.rack"
        case .app: "app"
        case .system: "apple.logo"
        case .other: "terminal"
        }
    }
}

enum PortOwner: Equatable {
    case process(pid: Int32)
    case brewService(pid: Int32, name: String)
    case docker(id: String)
}

struct PortEntry: Identifiable {
    let id: String
    var owner: PortOwner
    var ports: [Int]
    var exposed: Bool              // reachable from other devices on the network
    var name: String               // what to call it
    var lang: Lang
    var framework: String?
    var command: String            // full command line / image
    var exePath: String?
    var cwd: String?
    var appBundle: String?
    var isSystem = false
    var selected = false
    var status: Status = .idle

    var pid: Int32? {
        switch owner {
        case .process(let p), .brewService(let p, _): p
        case .docker: nil
        }
    }
    var canClose: Bool { !isSystem }
    var howItCloses: String {
        switch owner {
        case .process: "ينقفل البرنامج (نرسل له أمر إغلاق، ولو ما استجاب خلال 3 ثواني نقفله بالقوة)."
        case .brewService(_, let n): "خدمة Homebrew: نوقفها بـ brew services stop \(n) عشان ما ترجع تشتغل لحالها."
        case .docker: "حاوية Docker: نوقفها بـ docker stop. بياناتها ما تنحذف وتقدر تشغلها من جديد."
        }
    }
}

// ------------------------------------------------ store

@MainActor
final class PortStore: ObservableObject {
    @Published var entries: [PortEntry] = []
    @Published var loading = false
    @Published var busy = false
    @Published var lastResult: String?
    @Published var lastRefresh: Date?

    var selected: [PortEntry] { entries.filter { $0.selected && $0.canClose } }

    func setSelected(_ id: String, _ on: Bool) {
        if let i = entries.firstIndex(where: { $0.id == id }) { entries[i].selected = on }
    }
    /// Selects exactly these entries and clears the rest.
    func select(only ids: Set<String>) {
        for i in entries.indices { entries[i].selected = entries[i].canClose && ids.contains(entries[i].id) }
    }

    func refresh() async {
        guard !loading else { return }
        loading = true
        let old = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.selected) })
        var fresh = await Task.detached { PortStore.scan() }.value
        for i in fresh.indices { fresh[i].selected = old[fresh[i].id] ?? false }
        entries = fresh
        lastRefresh = Date()
        loading = false
    }

    func close(_ list: [PortEntry]) async {
        guard !list.isEmpty, !busy else { return }
        busy = true
        lastResult = nil
        var ok = 0, failed = 0
        for e in list {
            guard let i = entries.firstIndex(where: { $0.id == e.id }) else { continue }
            entries[i].status = .working
            let r = await Task.detached { PortStore.perform(e) }.value
            if let j = entries.firstIndex(where: { $0.id == e.id }) { entries[j].status = r; entries[j].selected = false }
            if case .done = r { ok += 1 } else { failed += 1 }
        }
        lastResult = "انقفل \(ok)" + (failed > 0 ? " — \(failed) ما انقفل" : "")
        busy = false
        try? await Task.sleep(nanoseconds: 800_000_000)
        await refresh()
    }

    // ------------------------------------------------ scanning (runs off the main thread)

    nonisolated static func scan() -> [PortEntry] {
        struct Raw { var cmd = ""; var ports = Set<Int>(); var exposed = false }
        var raws: [Int32: Raw] = [:]
        var cur: Int32 = 0
        for line in Shell.run(["lsof", "-nP", "-iTCP", "-sTCP:LISTEN", "-FpcLn"]).out.split(separator: "\n") {
            guard let tag = line.first else { continue }
            let val = String(line.dropFirst())
            switch tag {
            case "p": cur = Int32(val) ?? 0; if raws[cur] == nil { raws[cur] = Raw() }
            case "c": raws[cur]?.cmd = val
            case "n":
                guard let colon = val.lastIndex(of: ":"), let port = Int(val[val.index(after: colon)...]) else { continue }
                let addr = String(val[..<colon])
                raws[cur]?.ports.insert(port)
                if addr == "*" || addr == "0.0.0.0" || addr == "[::]" { raws[cur]?.exposed = true }
            default: break
            }
        }
        let me = ProcessInfo.processInfo.processIdentifier
        raws[me] = nil
        guard !raws.isEmpty else { return [] }

        // working folders of all of them in one call
        let pids = raws.keys.map(String.init).joined(separator: ",")
        var cwds: [Int32: String] = [:]
        var p: Int32 = 0
        for line in Shell.run(["lsof", "-a", "-d", "cwd", "-p", pids, "-Fpn"]).out.split(separator: "\n") {
            if line.hasPrefix("p") { p = Int32(line.dropFirst()) ?? 0 }
            if line.hasPrefix("n") { cwds[p] = String(line.dropFirst()) }
        }

        let brew = brewServicesByPid()
        let containers = dockerContainers()
        let dockerPorts = Set(containers.flatMap(\.ports))

        var out: [PortEntry] = []
        for (pid, raw) in raws {
            var ports = raw.ports.sorted()
            let exe = Shell.run(["ps", "-o", "comm=", "-p", String(pid)]).out.trimmingCharacters(in: .whitespacesAndNewlines)
            let args = Shell.run(["ps", "-o", "args=", "-p", String(pid)]).out.trimmingCharacters(in: .whitespacesAndNewlines)
            let isDockerBackend = raw.cmd.hasPrefix("com.docke") || exe.contains("Docker.app")
            if isDockerBackend {
                ports.removeAll { dockerPorts.contains($0) }      // shown as their containers instead
                if ports.isEmpty { continue }
            }
            let bundle = appBundle(of: exe) ?? appBundle(of: args)
            let (lang, fw) = detect(exe: exe, args: args, bundle: bundle)
            let system = exe.hasPrefix("/System/") || exe.hasPrefix("/usr/libexec/") || exe.hasPrefix("/usr/sbin/")
            let appName = bundle.map { FileManager.default.displayName(atPath: $0).replacingOccurrences(of: ".app", with: "") }
            let exeName = (exe as NSString).lastPathComponent
            var name = appName ?? exeName
            if let appName, appBundle(of: exe) == nil || !exe.hasSuffix("/MacOS/" + exeName) || exe.contains("Helper") {
                // a helper running inside an app, e.g. an editor's language server
                if !exeName.isEmpty && exeName != appName { name = "\(exeName) — من \(appName)" }
            }
            if name.isEmpty { name = raw.cmd }
            // "node" says little: name dev servers after their project folder instead
            let runtimes: [Lang] = [.node, .python, .ruby, .java, .php, .dotnet, .go, .rust]
            if bundle == nil, runtimes.contains(lang), let cwd = cwds[pid], cwd != "/", cwd != Shell.home {
                let last = (cwd as NSString).lastPathComponent
                let parentPath = (cwd as NSString).deletingLastPathComponent
                let parent = (parentPath as NSString).lastPathComponent
                name = ["apps", "packages", "services", "src"].contains(parent)
                    ? ((parentPath as NSString).deletingLastPathComponent as NSString).lastPathComponent + "/" + last
                    : last
            }
            let owner: PortOwner = brew[pid].map { .brewService(pid: pid, name: $0) } ?? .process(pid: pid)
            if case .brewService(_, let n) = owner { name = n + " (خدمة Homebrew)" }
            out.append(PortEntry(id: "pid:\(pid)", owner: owner, ports: ports, exposed: raw.exposed,
                                 name: name, lang: system ? .system : lang, framework: fw,
                                 command: args.isEmpty ? exe : args, exePath: exe.isEmpty ? nil : exe,
                                 cwd: cwds[pid].flatMap { $0 == "/" ? nil : $0 }, appBundle: bundle,
                                 isSystem: system))
        }
        for c in containers {
            let (lang, _) = detect(exe: c.image, args: c.image, bundle: nil)
            out.append(PortEntry(id: "docker:" + c.id, owner: .docker(id: c.id), ports: c.ports, exposed: c.exposed,
                                 name: c.name, lang: lang == .other ? .docker : lang, framework: "Docker",
                                 command: c.image, exePath: nil, cwd: nil, appBundle: nil))
        }
        return out.sorted { ($0.isSystem ? 1 : 0, $0.ports.first ?? 0) < ($1.isSystem ? 1 : 0, $1.ports.first ?? 0) }
    }

    nonisolated static func appBundle(of exe: String) -> String? {
        guard let r = exe.range(of: ".app/") else { return nil }
        var head = String(exe[..<r.lowerBound])
        // in a command line, the path starts at the last " /" (e.g. "node /Applications/X.app/...")
        if let s = head.range(of: " /", options: .backwards) { head = String(head[head.index(after: s.lowerBound)...]) }
        guard head.hasPrefix("/") else { return nil }
        return head + ".app"
    }

    nonisolated static func detect(exe: String, args: String, bundle: String?) -> (Lang, String?) {
        let base = (exe as NSString).lastPathComponent.lowercased()
        let a = args.lowercased()
        func has(_ words: String...) -> Bool { words.contains { a.contains($0) } }

        if base.hasPrefix("next-server") || a.hasPrefix("next-server") { return (.node, "Next.js") }
        if base.hasPrefix("node") || base == "bun" || base == "deno" || base.hasPrefix("npm") {
            let fw: String? =
                has("next") ? "Next.js" : has("vite") ? "Vite" : has("nuxt") ? "Nuxt" : has("expo") ? "Expo" :
                has("react-scripts") ? "React" : has("@nestjs", "nest start") ? "NestJS" : has("astro") ? "Astro" :
                has("remix") ? "Remix" : has("svelte") ? "SvelteKit" : has("storybook") ? "Storybook" :
                has("webpack") ? "Webpack" : has("metro") ? "React Native (Metro)" :
                base == "bun" ? "Bun" : base == "deno" ? "Deno" : nil
            return (.node, fw)
        }
        if base.hasPrefix("python") || base.hasPrefix("uvicorn") || base.hasPrefix("gunicorn") || base == "uv" {
            let fw: String? = has("manage.py", "django") ? "Django" : has("uvicorn", "fastapi") ? "FastAPI" :
                has("flask") ? "Flask" : has("streamlit") ? "Streamlit" : has("jupyter") ? "Jupyter" :
                has("gunicorn") ? "Gunicorn" : nil
            return (.python, fw)
        }
        if base.hasPrefix("ruby") || base == "puma" || has("rails") { return (.ruby, has("rails") ? "Rails" : nil) }
        if base == "java" || has("gradle") { return (.java, has("spring") ? "Spring" : has("gradle") ? "Gradle" : nil) }
        if base.hasPrefix("php") { return (.php, has("artisan") ? "Laravel" : nil) }
        if base == "dotnet" { return (.dotnet, nil) }
        if base.hasPrefix("postgres") { return (.postgres, nil) }
        if base.hasPrefix("mysql") || base.hasPrefix("mariadb") { return (.mysql, nil) }
        if base.hasPrefix("redis") { return (.redis, nil) }
        if base.hasPrefix("mongo") { return (.mongo, nil) }
        if base.hasPrefix("nginx") { return (.nginx, nil) }
        if base.hasPrefix("com.docke") || exe.contains("Docker.app") { return (.docker, nil) }
        // docker images
        if a.contains("postgres") { return (.postgres, nil) }
        if a.contains("mysql") || a.contains("mariadb") { return (.mysql, nil) }
        if a.contains("redis") { return (.redis, nil) }
        if a.contains("mongo") { return (.mongo, nil) }
        if a.contains("nginx") { return (.nginx, nil) }
        if a.contains("python") { return (.python, nil) }
        if a.contains("node") { return (.node, nil) }
        if bundle != nil { return (.app, nil) }
        if exe.contains("/go/bin/") || exe.contains("/go-build") { return (.go, nil) }
        if exe.contains("/target/debug/") || exe.contains("/target/release/") || exe.contains(".cargo") { return (.rust, nil) }
        return (.other, nil)
    }

    /// `brew services` starts Ruby and takes a second or two of CPU, so keep its answer for a minute.
    nonisolated(unsafe) private static var brewCache: (at: Date, map: [Int32: String])?
    nonisolated private static let brewLock = NSLock()

    nonisolated static func brewServicesByPid() -> [Int32: String] {
        brewLock.lock(); defer { brewLock.unlock() }
        if let c = brewCache, Date().timeIntervalSince(c.at) < 60 { return c.map }
        let map = loadBrewServices()
        brewCache = (Date(), map)
        return map
    }

    nonisolated private static func loadBrewServices() -> [Int32: String] {
        guard Shell.has("brew") else { return [:] }
        let data = Data(Shell.run(["brew", "services", "info", "--all", "--json"]).out.utf8)
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [:] }
        var out: [Int32: String] = [:]
        for s in arr {
            if let pid = s["pid"] as? Int, let name = s["name"] as? String { out[Int32(pid)] = name }
        }
        return out
    }

    struct Container { var id, name, image: String; var ports: [Int]; var exposed: Bool }

    nonisolated static func dockerContainers() -> [Container] {
        guard Shell.has("docker") else { return [] }
        let r = Shell.run(["docker", "ps", "--format", "{{.ID}}|{{.Names}}|{{.Image}}|{{.Ports}}"])
        guard r.code == 0 else { return [] }
        return r.out.split(separator: "\n").compactMap { line in
            let f = line.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard f.count == 4 else { return nil }
            var ports = Set<Int>(); var exposed = false
            // "127.0.0.1:59000->9000/tcp, :::5432->5432/tcp"
            for part in f[3].split(separator: ",") {
                let s = part.trimmingCharacters(in: .whitespaces)
                guard let arrow = s.range(of: "->") else { continue }
                let host = s[..<arrow.lowerBound]
                guard let colon = host.lastIndex(of: ":"), let p = Int(host[host.index(after: colon)...]) else { continue }
                ports.insert(p)
                let addr = host[..<colon]
                if addr == "0.0.0.0" || addr == "::" || addr == "" { exposed = true }
            }
            guard !ports.isEmpty else { return nil }
            return Container(id: f[0], name: f[1], image: f[2], ports: ports.sorted(), exposed: exposed)
        }
    }

    // ------------------------------------------------ closing

    nonisolated static func perform(_ e: PortEntry) -> Status {
        guard e.canClose else { return .failed("تابع للنظام") }
        switch e.owner {
        case .docker(let id):
            return Shell.run(["docker", "stop", id]).code == 0 ? .done("توقفت") : .failed("docker stop فشل")
        case .brewService(let pid, let name):
            if Shell.run(["brew", "services", "stop", name]).code == 0 { return .done("الخدمة توقفت") }
            return terminate(pid)
        case .process(let pid):
            return terminate(pid)
        }
    }

    nonisolated static func terminate(_ pid: Int32) -> Status {
        guard kill(pid, SIGTERM) == 0 else {
            return errno == ESRCH ? .done("كان مقفول") : .failed("ما عندي صلاحية")
        }
        for _ in 0..<30 {
            if kill(pid, 0) != 0 { return .done("انقفل") }
            usleep(100_000)
        }
        kill(pid, SIGKILL)
        usleep(300_000)
        return kill(pid, 0) != 0 ? .done("انقفل بالقوة") : .failed("ما رضى ينقفل")
    }
}
