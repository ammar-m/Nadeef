import SwiftUI
import AppKit

struct ProcessesView: View {
    @EnvironmentObject var procs: ProcStore
    @AppStorage("procKind") private var kind: ProcKind = .all
    @AppStorage("procSort") private var sort: ProcSort = .memory
    @AppStorage("procLimit") private var limit = 50
    @State private var search = ""
    @State private var live = true
    @State private var confirm: [ProcGroup] = []
    @State private var confirmForce = false
    @State private var showConfirm = false

    var filtered: [ProcGroup] {
        let list = procs.groups.filter { g in
            (kind == .all || g.kind == kind) &&
            (search.isEmpty || "\(g.name) \(g.detail) \(g.lang.label)".localizedCaseInsensitiveContains(search)
                || g.pids.contains { String($0) == search })
        }
        let sorted: [ProcGroup]
        switch sort {
        case .memory: sorted = list.sorted { $0.mem > $1.mem }
        case .cpu: sorted = list.sorted { ($0.cpu, $0.mem) > ($1.cpu, $1.mem) }
        case .name: sorted = list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        return Array(sorted.prefix(limit))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            filters
            Divider()
            if procs.groups.isEmpty {
                Spacer(); ProgressView("جاري قياس الاستهلاك…"); Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(filtered) { g in
                            ProcRow(group: g, sort: sort) { force in
                                confirm = [g]; confirmForce = force; showConfirm = true
                            }
                            Divider().padding(.leading, 60)
                        }
                    }
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(.quaternary))
                    .padding(18)
                }
            }
            Divider()
            bottomBar
        }
        .task(id: live) {
            // refresh every 3 seconds while this tab is open
            await procs.refresh()
            while live && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if Task.isCancelled { break }
                await procs.refresh()
            }
        }
        .onChange(of: procs.groupByApp) { _, _ in Task { await procs.refresh() } }
        .confirmationDialog(confirmTitle, isPresented: $showConfirm, titleVisibility: .visible) {
            Button(confirmForce ? "إجبار على القفل" : "اقفل", role: .destructive) {
                Task { await procs.close(confirm, force: confirmForce) }
            }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text(confirm.map { "\($0.name) — \(human($0.mem))" }.joined(separator: "\n")
                 + (confirmForce ? "\n\nالإجبار يقفله فوراً بدون ما يحفظ — أي شغل ما حفظته يضيع."
                                 : "\n\nالتطبيقات تنقفل بالطريقة العادية وممكن تسألك تحفظ."))
        }
    }

    var confirmTitle: String {
        confirm.count == 1 ? "تقفل \(confirm[0].name)؟" : "تقفل \(String(confirm.count)) برامج؟"
    }

    // ------------------------------------------------ header: whole-machine numbers

    var header: some View {
        let s = procs.stats
        let (pressureText, pressureColor) = s.pressure
        return HStack(spacing: 14) {
            Image(systemName: "gauge.with.dots.needle.67percent").font(.system(size: 30)).foregroundStyle(.blue.gradient)
            VStack(alignment: .leading, spacing: 4) {
                Text("استهلاك الجهاز").font(.title2.bold())
                Text("مين ماكل الرام والمعالج الحين. يتحدث كل 3 ثواني.").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            StatCard(title: "المعالج", value: String(format: "%.0f%%", s.cpuUsed),
                     sub: "\(s.cores) أنوية", fraction: s.cpuUsed / 100,
                     color: s.cpuUsed > 80 ? .red : s.cpuUsed > 50 ? .orange : .green)
            StatCard(title: "الرام", value: "\(human(s.memUsed)) / \(human(s.memTotal))",
                     sub: pressureText, fraction: Double(s.memUsed) / Double(max(s.memTotal, 1)), color: pressureColor)
            StatCard(title: "مضغوط / Swap", value: "\(human(s.memCompressed)) / \(human(s.swapUsed))",
                     sub: "\(String(s.processCount)) عملية", fraction: nil, color: .secondary)
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 10)
    }

    var filters: some View {
        HStack(spacing: 12) {
            Picker("", selection: $kind) {
                ForEach(ProcKind.allCases.reversed()) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Picker("الترتيب:", selection: $sort) {
                ForEach(ProcSort.allCases) { Text($0.label).tag($0) }
            }
            .fixedSize()
            Picker("اعرض:", selection: $limit) {
                Text("أعلى 20").tag(20); Text("أعلى 50").tag(50); Text("الكل").tag(10_000)
            }
            .fixedSize()
            Spacer()
            TextField("بحث: اسم، PID…", text: $search).textFieldStyle(.roundedBorder).frame(width: 170)
        }
        .padding(.horizontal, 18).padding(.bottom, 12)
    }

    var bottomBar: some View {
        let sel = filtered.filter { $0.selected && $0.canClose }   // only rows on screen
        return HStack(spacing: 14) {
            if procs.busy {
                ProgressView().controlSize(.small); Text("جاري القفل…")
            } else if let r = procs.lastResult {
                Label(r, systemImage: "checkmark.seal.fill").foregroundStyle(.green).lineLimit(1)
            }
            Toggle("جمّع حسب التطبيق", isOn: $procs.groupByApp).toggleStyle(.checkbox)
                .help("مثلاً كل عمليات Chrome تطلع كسطر واحد")
            Toggle("تحديث تلقائي", isOn: $live).toggleStyle(.checkbox)
            if procs.loading { ProgressView().controlSize(.mini) }
            Spacer()
            Button("فتح مراقب النشاط") {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
            }
            if !sel.isEmpty {
                Button("إلغاء التحديد") { procs.deselectAll() }
                Text("\(human(sel.reduce(0) { $0 + $1.mem })) رام").foregroundStyle(.secondary)
            }
            Button { confirm = sel; confirmForce = false; showConfirm = true } label: {
                Label("اقفل المحدد (\(String(sel.count)))", systemImage: "xmark.circle.fill").padding(.horizontal, 4)
            }
            .buttonStyle(.borderedProminent).tint(.red).controlSize(.large)
            .disabled(sel.isEmpty || procs.busy)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(.bar)
    }
}

struct StatCard: View {
    let title: String, value: String, sub: String
    let fraction: Double?
    let color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.callout.bold().monospacedDigit()).lineLimit(1)
            if let f = fraction {
                ProgressView(value: min(max(f, 0), 1)).tint(color)
            }
            Text(sub).font(.caption2).foregroundStyle(fraction == nil ? .secondary : color).lineLimit(1)
        }
        .frame(width: 150, alignment: .leading)
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
    }
}

struct ProcRow: View {
    @EnvironmentObject var procs: ProcStore
    let group: ProcGroup
    let sort: ProcSort
    let onClose: (_ force: Bool) -> Void
    @State private var info = false

    var body: some View {
        let total = Double(procs.stats.memTotal)
        HStack(spacing: 12) {
            Toggle("", isOn: Binding(get: { group.selected }, set: { procs.setSelected(group.id, $0) }))
                .toggleStyle(.checkbox).labelsHidden()
                .disabled(!group.canClose || procs.busy)
                .frame(width: 18)
            icon.frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(group.name).fontWeight(.semibold).lineLimit(1)
                    tag(group.kind.label, group.kind.color)
                    if group.pids.count > 1 {
                        Text("\(String(group.pids.count)) عملية").font(.caption2).foregroundStyle(.secondary)
                    }
                    if group.isSelf { tag("هذا التطبيق", .blue) }
                }
                PathText(group.detail).font(.caption).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 8)
            StatusBadge(status: group.status)

            meter(label: String(format: "%.1f%%", group.cpu), fraction: group.cpu / 100,
                  color: group.cpu > 80 ? .red : group.cpu > 30 ? .orange : .green, strong: sort == .cpu)
                .help("المعالج (100% = نواة وحدة كاملة)")
            meter(label: human(group.mem), fraction: Double(group.mem) / max(total, 1) * 4,
                  color: Double(group.mem) > total * 0.15 ? .red : Double(group.mem) > total * 0.05 ? .orange : .blue,
                  strong: sort == .memory)
                .help("الرام")

            Button { info.toggle() } label: { Image(systemName: "info.circle") }
                .buttonStyle(.borderless)
                .popover(isPresented: $info, arrowEdge: .bottom) {
                    ProcInfo(group: group, onForce: { info = false; onClose(true) })
                        .environment(\.layoutDirection, .rightToLeft)
                }
            Button { NSWorkspace.shared.selectFile(group.appBundle ?? group.exePath, inFileViewerRootedAtPath: "") } label: {
                Image(systemName: "folder")
            }
            .buttonStyle(.borderless).help("اعرضه في Finder")
            .disabled(!group.exePath.hasPrefix("/"))
            Button { onClose(false) } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(group.canClose ? .red : .gray)
            }
            .buttonStyle(.borderless)
            .help(group.canClose ? "اقفله" : group.isSelf ? "هذا التطبيق نفسه" : "تابع للنظام")
            .disabled(!group.canClose || procs.busy)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture { if group.canClose && !procs.busy { procs.setSelected(group.id, !group.selected) } }
        .opacity(group.kind == .system ? 0.65 : group.status == .working ? 0.5 : 1)
    }

    func meter(label: String, fraction: Double, color: Color, strong: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(label).font((strong ? Font.callout.bold() : .callout).monospacedDigit())
            GeometryReader { geo in
                ZStack(alignment: .trailing) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(color).frame(width: geo.size.width * min(max(fraction, 0.02), 1))
                }
            }
            .frame(height: 4)
        }
        .frame(width: 82)
    }

    @ViewBuilder var icon: some View {
        if let b = group.appBundle {
            Image(nsImage: NSWorkspace.shared.icon(forFile: b)).resizable()
        } else {
            Image(systemName: group.lang.icon).font(.title3).foregroundStyle(group.lang.color)
                .frame(width: 32, height: 32)
                .background(group.lang.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    func tag(_ s: String, _ c: Color) -> some View {
        Text(s).font(.caption2.bold())
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(c.opacity(0.15), in: Capsule())
            .foregroundStyle(c)
    }
}

struct ProcInfo: View {
    let group: ProcGroup
    let onForce: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(group.name).font(.headline)
            line("النوع", group.kind.label + (group.lang == .other || group.lang == .app || group.lang == .system ? "" : " — " + group.lang.label))
            line("المعالج", String(format: "%.1f%%", group.cpu) + " (100% = نواة وحدة)")
            line("الرام", human(group.mem))
            mono("PID", group.pids.prefix(30).map(String.init).joined(separator: ", ") + (group.pids.count > 30 ? " …" : ""))
            mono("المكان", tilde(group.exePath))
            if group.kind == .system {
                Text("هذا تابع لنظام macOS أو مستخدم ثاني — ما نقفله.").font(.callout).foregroundStyle(.secondary)
            } else if group.canClose {
                Button(role: .destructive, action: onForce) {
                    Label("إجبار على القفل", systemImage: "bolt.fill")
                }
                Text("استخدمه بس إذا البرنامج معلّق وما يرضى ينقفل.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 360, alignment: .leading)
    }
    func line(_ t: String, _ v: String) -> some View {
        HStack(alignment: .top) {
            Text(t).font(.caption.bold()).foregroundStyle(.secondary).frame(width: 60, alignment: .leading)
            Text(v)
        }
    }
    func mono(_ t: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(t).font(.caption.bold()).foregroundStyle(.secondary)
            Text(v).font(.caption.monospaced()).textSelection(.enabled).lineLimit(4)
                .environment(\.layoutDirection, .leftToRight)
        }
    }
}
