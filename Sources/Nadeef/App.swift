import SwiftUI
import AppKit

@main
struct NadeefApp: App {
    @StateObject private var store = Store()
    @StateObject private var ports = PortStore()
    @StateObject private var procs = ProcStore()

    init() {
        // a SwiftPM binary needs this to show up as a normal app with a Dock icon
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        WindowGroup("نظيف") {
            ContentView()
                .environmentObject(store)
                .environmentObject(ports)
                .environmentObject(procs)
                .environment(\.layoutDirection, .rightToLeft)
        }
        .defaultSize(width: 1080, height: 780)
        .commands { CommandGroup(replacing: .newItem) {} }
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
