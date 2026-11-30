import Foundation

/// Weekly automatic cleanup: a LaunchAgent that runs cleanup-caches.sh --auto
/// (safe caches only — never projects, big files or the review list).
enum Schedule {
    static let label = "com.nadeef.weekly"
    static var plist: String { Shell.home + "/Library/LaunchAgents/\(label).plist" }
    static var scriptCopy: String { Shell.home + "/Library/Application Support/Nadeef/cleanup-caches.sh" }
    static var reportsDir: String { Shell.home + "/cleanup-reports" }

    static var isOn: Bool { Shell.exists(plist) }

    static func enable() throws {
        guard let src = Bundle.main.path(forResource: "cleanup-caches", ofType: "sh") else {
            throw NSError(domain: "Nadeef", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "سكربت التنظيف مو موجود داخل التطبيق"])
        }
        let fm = FileManager.default
        try fm.createDirectory(atPath: (scriptCopy as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? fm.removeItem(atPath: scriptCopy)
        try fm.copyItem(atPath: src, toPath: scriptCopy)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptCopy)

        let dict: [String: Any] = [
            "Label": label,
            "ProgramArguments": ["/bin/bash", scriptCopy, "--auto"],
            // كل يوم جمعة الساعة 11 الصبح
            "StartCalendarInterval": ["Weekday": 5, "Hour": 11, "Minute": 0],
            "StandardOutPath": "/dev/null",
            "StandardErrorPath": "/dev/null",
        ]
        try fm.createDirectory(atPath: (plist as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        try data.write(to: URL(fileURLWithPath: plist))
        Shell.run(["launchctl", "bootout", "gui/\(getuid())/\(label)"])
        Shell.run(["launchctl", "bootstrap", "gui/\(getuid())", plist])
    }

    static func disable() {
        Shell.run(["launchctl", "bootout", "gui/\(getuid())/\(label)"])
        try? FileManager.default.removeItem(atPath: plist)
    }
}
