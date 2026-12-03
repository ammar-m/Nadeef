import SwiftUI
import AppKit

@main
struct NadeefApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = Store()
    @StateObject private var ports = PortStore()
    @StateObject private var procs = ProcStore()
    @StateObject private var monitor = SysMonitor()

    var body: some Scene {
        Window("نظيف", id: "main") {
            ContentView()
                .environmentObject(store)
                .environmentObject(ports)
                .environmentObject(procs)
                .environment(\.layoutDirection, .rightToLeft)
        }
        .defaultSize(width: 1080, height: 780)
        .commands { CommandGroup(replacing: .newItem) {} }

        // the small icon at the top of the screen; it keeps running after the window is closed
        MenuBarExtra {
            MenuPanel()
                .environmentObject(monitor)
                .environmentObject(ports)
                .environmentObject(procs)
                .environment(\.layoutDirection, .rightToLeft)
        } label: {
            MenuBarLabel().environmentObject(monitor)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ note: Notification) {
        if UserDefaults.standard.bool(forKey: "startHidden") {
            // start in the menu bar only
            DispatchQueue.main.async {
                NSApp.windows.filter(Self.isMainWindow).forEach { $0.close() }
                NSApp.setActivationPolicy(.accessory)
            }
        } else {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
        // closing the window keeps Nadeef in the menu bar and takes it out of the Dock
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { n in
            guard let w = n.object as? NSWindow, Self.isMainWindow(w) else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                if !NSApp.windows.contains(where: { Self.isMainWindow($0) && $0.isVisible }) {
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Clicking the Dock icon brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { true }

    static func isMainWindow(_ w: NSWindow) -> Bool {
        w.identifier?.rawValue.hasPrefix("main") == true
    }
}

enum Tab: String, CaseIterable {
    case clean = "التنظيف"
    case usage = "الاستهلاك"
    case ports = "البورتات المفتوحة"
    var icon: String {
        switch self {
        case .clean: "sparkles"
        case .usage: "gauge.with.dots.needle.67percent"
        case .ports: "network"
        }
    }
}

struct ContentView: View {
    @AppStorage("tab") private var tab: Tab = .clean
    @State private var fdaOK = Store.hasFullDiskAccess
    @State private var fdaLater = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                ForEach(Tab.allCases.reversed(), id: \.self) { t in Label(t.rawValue, systemImage: t.icon).tag(t) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .frame(width: 480)
            .padding(.top, 10).padding(.bottom, 2)
            if !fdaOK && !fdaLater {
                HStack(spacing: 10) {
                    Image(systemName: "lock.shield.fill").font(.title2).foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("macOS بيسألك عن كل مجلد (التنزيلات، المستندات، سطح المكتب…)").fontWeight(.semibold)
                        Text("أعط التطبيق «الوصول الكامل للقرص» مرة وحدة وما يسألك بعدها أبداً: اضغط الزر ← فعّل «Nadeef» ← أعد فتح التطبيق.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("لاحقاً") { fdaLater = true }
                    Button("أعطه الصلاحية") { Store.openFullDiskAccessSettings() }
                        .buttonStyle(.borderedProminent)
                }
                .padding(12)
                .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 18).padding(.top, 8)
            }
            switch tab {
            case .clean: CleanerView()
            case .usage: ProcessesView()
            case .ports: PortsView()
            }
        }
        .frame(minWidth: 1000, minHeight: 600)
        // re-check when you come back from System Settings
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            fdaOK = Store.hasFullDiskAccess
        }
    }
}
