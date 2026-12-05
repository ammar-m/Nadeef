import Foundation

/// Runs command-line tools without a shell, with the usual tool folders on PATH
/// (an app opened from Finder starts with a bare PATH).
enum Shell {
    static let home = NSHomeDirectory()

    static let env: [String: String] = {
        var e = ProcessInfo.processInfo.environment
        let extra = "/opt/homebrew/bin:/usr/local/bin:\(home)/.local/bin:\(home)/.cargo/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        e["PATH"] = extra + ":" + (e["PATH"] ?? "")
        return e
    }()

    @discardableResult
    static func run(_ args: [String]) -> (code: Int32, out: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = args
        p.environment = env
        p.currentDirectoryURL = URL(fileURLWithPath: home)
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// Runs a bash script; extra values are passed as $1, $2 ... (never pasted into the script).
    @discardableResult
    static func bash(_ script: String, _ args: [String] = []) -> (code: Int32, out: String) {
        run(["/bin/bash", "-c", script, "bash"] + args)
    }

    nonisolated(unsafe) private static var hasCache: [String: Bool] = [:]
    private static let hasLock = NSLock()

    /// Whether a tool is installed (remembered, so polling doesn't start a shell every time).
    static func has(_ tool: String) -> Bool {
        hasLock.lock(); defer { hasLock.unlock() }
        if let v = hasCache[tool] { return v }
        let v = bash("command -v \"$1\" >/dev/null 2>&1", [tool]).code == 0
        hasCache[tool] = v
        return v
    }

    static func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    /// Size on disk in bytes (du), or nil when the path is missing.
    static func du(_ path: String) -> Int64? {
        guard exists(path) else { return nil }
        let r = run(["du", "-sk", path])
        guard let last = r.out.split(separator: "\n").last,
              let kb = Int64(last.split(separator: "\t").first ?? "") else { return nil }
        return kb * 1024
    }
}

func human(_ bytes: Int64) -> String {
    let b = Double(bytes)
    if b >= 1_073_741_824 { return String(format: "%.1f GB", b / 1_073_741_824) }
    if b >= 1_048_576 { return String(format: "%.0f MB", b / 1_048_576) }
    if b >= 1024 { return String(format: "%.0f KB", b / 1024) }
    return "0 MB"
}

func tilde(_ path: String) -> String {
    path.hasPrefix(Shell.home) ? "~" + path.dropFirst(Shell.home.count) : path
}
