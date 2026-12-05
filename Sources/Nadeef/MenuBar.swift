import SwiftUI
import AppKit
import ServiceManagement

// ------------------------------------------------ live numbers, cheap enough to run all the time

/// Reads CPU and memory straight from the kernel (no `top`), every few seconds.
@MainActor
final class SysMonitor: ObservableObject {
    @Published var cpu: Double = 0                 // 0...100, whole machine
    @Published var memUsed: Int64 = 0
    @Published var memCompressed: Int64 = 0
    let memTotal = Int64(ProcessInfo.processInfo.physicalMemory)
    @Published var diskFree: Int64 = 0

    private var lastTicks: (busy: UInt64, total: UInt64)?
    private var timer: Timer?

    /// True while the drop-down panel is on screen.
    var panelOpen = false { didSet { updateTimer() } }

    init() {
        sample()
        updateTimer()
        // the menu bar style lives in UserDefaults; start or stop the timer when it changes
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.updateTimer() }
        }
    }

    /// Only tick when someone can see the numbers: the panel is open, or the icon shows RAM/CPU.
    /// With just the icon and the panel closed, Nadeef does nothing at all in the background.
    private func updateTimer() {
        let style = UserDefaults.standard.string(forKey: "menuLabel") ?? MenuLabelStyle.icon.rawValue
        let needed = panelOpen || style != MenuLabelStyle.icon.rawValue
        if needed, timer == nil {
            sample()
            let t = Timer(timeInterval: panelOpen ? 3 : 5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.sample() }
            }
            t.tolerance = 1          // lets macOS batch the wakeups with others
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if !needed, let t = timer {
            t.invalidate()
            timer = nil
        }
    }

    var memFraction: Double { Double(memUsed) / Double(max(memTotal, 1)) }
    var memColor: Color { memFraction > 0.9 ? .red : memFraction > 0.75 ? .orange : .green }
    var cpuColor: Color { cpu > 80 ? .red : cpu > 50 ? .orange : .green }

    func sample() {
        // CPU: difference in tick counters since the last sample
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        if kr == KERN_SUCCESS {
            let user = UInt64(load.cpu_ticks.0), sys = UInt64(load.cpu_ticks.1)
            let idle = UInt64(load.cpu_ticks.2), nice = UInt64(load.cpu_ticks.3)
            let busy = user + sys + nice, total = busy + idle
            if let last = lastTicks, total > last.total {
                let v = (Double(busy - last.busy) / Double(total - last.total) * 100).rounded()
                if v != cpu { cpu = v }
            }
            lastTicks = (busy, total)
        }

        // memory: what Activity Monitor calls "Memory Used" (app + wired + compressed)
        var vm = vm_statistics64()
        var vmCount = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let vkr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &vmCount)
            }
        }
        if vkr == KERN_SUCCESS {
            let page = Int64(vm_kernel_page_size)
            let app = Int64(vm.internal_page_count) - Int64(vm.purgeable_count)
            let comp = Int64(vm.compressor_page_count) * page
            let used = (app + Int64(vm.wire_count) + Int64(vm.compressor_page_count)) * page
            let step = memTotal / 1000      // ignore changes under 0.1%
            if abs(comp - memCompressed) > step { memCompressed = comp }
            if abs(used - memUsed) > step { memUsed = used }
        }

        if let v = try? URL(fileURLWithPath: NSHomeDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]) {
            let free = v.volumeAvailableCapacityForImportantUsage ?? 0
            if abs(free - diskFree) > 50_000_000 { diskFree = free }
        }
    }
}

// ------------------------------------------------ launch at login

enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }
    static func set(_ on: Bool) throws {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}

// ------------------------------------------------ the icon in the menu bar

enum MenuLabelStyle: String, CaseIterable, Identifiable {
    case icon, ram, cpu
    var id: String { rawValue }
    var label: String {
        switch self {
        case .icon: "الأيقونة بس"
        case .ram: "الأيقونة + الرام"
        case .cpu: "الأيقونة + المعالج"
        }
    }
}

struct MenuBarLabel: View {
    @EnvironmentObject var mon: SysMonitor
    @AppStorage("menuLabel") private var style: MenuLabelStyle = .icon

    var body: some View {
        switch style {
        case .icon: Image(systemName: "sparkles")
        case .ram:
            HStack(spacing: 3) { Image(systemName: "sparkles"); Text(String(format: "%.0f%%", mon.memFraction * 100)) }
        case .cpu:
            HStack(spacing: 3) { Image(systemName: "sparkles"); Text(String(format: "%.0f%%", mon.cpu)) }
        }
    }
}

// ------------------------------------------------ the panel that drops down

struct MenuPanel: View {
    @EnvironmentObject var mon: SysMonitor
    @EnvironmentObject var procs: ProcStore
    @EnvironmentObject var ports: PortStore
    @Environment(\.openWindow) private var openWindow
    @AppStorage("tab") private var tab: Tab = .clean
    @AppStorage("menuLabel") private var labelStyle: MenuLabelStyle = .icon
    @State private var topBy: ProcSort = .memory
    @State private var loginOn = LoginItem.isOn
    @AppStorage("startHidden") private var startHidden = false
    @State private var loginError: String?
    @State private var isOpen = false

    var topApps: [ProcGroup] {
        let list = procs.groups.filter { $0.kind != .system }
        return Array((topBy == .memory ? list.sorted { $0.mem > $1.mem } : list.sorted { $0.cpu > $1.cpu }).prefix(5))
    }
    var devServers: [PortEntry] {
        ports.entries.filter { [.dev, .database, .docker].contains(PortCategory.of($0)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // header
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 24, height: 24)
                Text("نظيف").font(.headline)
                Spacer()
                if procs.loading || ports.loading { ProgressView().controlSize(.mini) }
                Button { open(.clean) } label: { Image(systemName: "macwindow") }
                    .buttonStyle(.borderless).help("افتح نظيف")
            }

            // the three numbers
            HStack(spacing: 8) {
                mini("المعالج", String(format: "%.0f%%", mon.cpu), mon.cpu / 100, mon.cpuColor)
                mini("الرام", "\(human(mon.memUsed)) / \(human(mon.memTotal))", mon.memFraction, mon.memColor)
                mini("القرص الفاضي", human(mon.diskFree), nil, .secondary)
            }

            // who's using the most
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("الأكثر استهلاكاً").font(.subheadline.bold())
                    Spacer()
                    Picker("", selection: $topBy) {
                        Text("المعالج").tag(ProcSort.cpu)
                        Text("الرام").tag(ProcSort.memory)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                if topApps.isEmpty {
                    Text("جاري القياس…").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(topApps) { g in
                    HStack(spacing: 8) {
                        if let b = g.appBundle {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: b)).resizable().frame(width: 18, height: 18)
                        } else {
                            Image(systemName: g.lang.icon).foregroundStyle(g.lang.color).frame(width: 18)
                        }
                        Text(g.name).lineLimit(1)
                        Spacer()
                        Text(topBy == .memory ? human(g.mem) : String(format: "%.0f%%", g.cpu))
                            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        ConfirmButton(enabled: g.canClose, help: "اقفله") {
                            Task { await procs.close([g], force: false) }
                        }
                    }
                }
            }

            Divider()

            // dev servers and databases on ports
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("سيرفرات التطوير (\(String(devServers.count)))").font(.subheadline.bold())
                    Spacer()
                    if devServers.count > 1 {
                        ConfirmButton(enabled: !ports.busy, title: "اقفل الكل", help: "يقفل كل السيرفرات وقواعد البيانات اللي تحت") {
                            Task { await ports.close(devServers) }
                        }
                    }
                }
                if devServers.isEmpty {
                    Text(ports.loading ? "جاري البحث…" : "ما فيه سيرفرات شغالة 👌").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(devServers.prefix(7)) { e in
                    HStack(spacing: 8) {
                        Text(verbatim: e.ports.first.map(String.init) ?? "")
                            .font(.callout.monospaced().bold()).frame(width: 48, alignment: .leading)
                            .environment(\.layoutDirection, .leftToRight)
                        Text(e.name).lineLimit(1)
                        Text(e.framework ?? e.lang.label).font(.caption2).foregroundStyle(e.lang.color)
                        Spacer()
                        if let p = e.ports.first {
                            Button { NSWorkspace.shared.open(URL(string: "http://localhost:\(p)")!) } label: {
                                Image(systemName: "safari")
                            }
                            .buttonStyle(.borderless).help("افتح في المتصفح")
                        }
                        ConfirmButton(enabled: e.canClose && !ports.busy, help: "اقفله") {
                            Task { await ports.close([e]) }
                        }
                    }
                }
                if devServers.count > 7 {
                    Button("و\(String(devServers.count - 7)) غيرها…") { open(.ports) }.buttonStyle(.link)
                }
            }

            Divider()

            // shortcuts
            HStack(spacing: 8) {
                Button { open(.clean) } label: { Label("التنظيف", systemImage: "sparkles") }
                Button { open(.usage) } label: { Label("الاستهلاك", systemImage: "gauge.with.dots.needle.67percent") }
                Button { open(.ports) } label: { Label("البورتات", systemImage: "network") }
            }
            .controlSize(.small)

            VStack(alignment: .leading, spacing: 6) {
                Toggle("يشتغل مع تشغيل الجهاز", isOn: $loginOn)
                    .onChange(of: loginOn) { _, on in
                        do { try LoginItem.set(on); loginError = nil }
                        catch { loginError = error.localizedDescription; loginOn = LoginItem.isOn }
                    }
                if let e = loginError { Text(e).font(.caption2).foregroundStyle(.red) }
                Toggle("ابدأ في الخلفية بدون نافذة", isOn: $startHidden)
                Picker("في شريط القوائم:", selection: $labelStyle) {
                    ForEach(MenuLabelStyle.allCases) { Text($0.label).tag($0) }
                }
                .fixedSize()
            }
            .font(.callout)

            HStack {
                Spacer()
                Button("إنهاء نظيف") { NSApp.terminate(nil) }.controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 380)
        // MenuBarExtra keeps this view alive after the panel closes, so .task alone would keep
        // running `top`, `lsof`, `brew` … forever. Watch the panel's window instead.
        .background(PanelVisibility { isOpen = $0 })
        .onChange(of: isOpen) { _, open in mon.panelOpen = open }
        .task(id: isOpen) {
            guard isOpen else { return }
            async let p: Void = ports.refresh()
            async let q: Void = procs.refresh()
            _ = await (p, q)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if Task.isCancelled { break }
                await procs.refresh()
                await ports.refresh()
            }
        }
    }

    func open(_ t: Tab) {
        tab = t
        NSApp.setActivationPolicy(.regular)
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }

    func mini(_ title: String, _ value: String, _ fraction: Double?, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.caption.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8)
            if let f = fraction { ProgressView(value: min(max(f, 0), 1)).tint(color) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Reports whether the window holding this view is open (the menu bar panel is key while shown).
struct PanelVisibility: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> Watcher { Watcher(onChange) }
    func updateNSView(_ v: Watcher, context: Context) {}

    final class Watcher: NSView {
        let onChange: (Bool) -> Void
        private var tokens: [NSObjectProtocol] = []
        init(_ f: @escaping (Bool) -> Void) { onChange = f; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tokens.forEach(NotificationCenter.default.removeObserver)
            tokens = []
            guard let w = window else { report(false); return }
            let nc = NotificationCenter.default
            for (name, open) in [(NSWindow.didBecomeKeyNotification, true),
                                 (NSWindow.didResignKeyNotification, false),
                                 (NSWindow.willCloseNotification, false)] {
                tokens.append(nc.addObserver(forName: name, object: w, queue: .main) { [weak self] _ in self?.report(open) })
            }
            report(w.isKeyWindow && w.isVisible)
        }

        private func report(_ open: Bool) {
            DispatchQueue.main.async { self.onChange(open) }
        }

        deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
    }
}

/// A close button that needs two clicks: the first turns it into a red "sure?" for 3 seconds.
struct ConfirmButton: View {
    var enabled = true
    var title: String? = nil
    var help = ""
    let action: () -> Void
    @State private var armed = false

    var body: some View {
        Button {
            if armed { armed = false; action() }
            else {
                armed = true
                Task { try? await Task.sleep(nanoseconds: 3_000_000_000); armed = false }
            }
        } label: {
            if armed {
                Text("متأكد؟").font(.caption.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.red, in: Capsule())
            } else if let title {
                Text(title).font(.caption).foregroundStyle(.red)
            } else {
                Image(systemName: "xmark.circle.fill").foregroundStyle(enabled ? .red.opacity(0.8) : .gray.opacity(0.4))
            }
        }
        .buttonStyle(.borderless)
        .disabled(!enabled)
        .help(help)
    }
}
