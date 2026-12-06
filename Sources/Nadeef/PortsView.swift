import SwiftUI
import AppKit

struct PortsView: View {
    @EnvironmentObject var ports: PortStore
    @State private var search = ""
    @State private var confirm: [PortEntry] = []
    @State private var showConfirm = false
    @State private var showSystem = false
    @AppStorage("portCat") private var category: PortCategory = .all
    @AppStorage("portSort") private var sort: PortSort = .port
    @State private var onlyExposed = false

    var filtered: [PortEntry] {
        let list = ports.entries.filter { e in
            (showSystem || !e.isSystem || category == .system) &&
            (category == .all || PortCategory.of(e) == category) &&
            (!onlyExposed || e.exposed) &&
            (search.isEmpty || "\(e.name) \(e.ports.map(String.init).joined(separator: " ")) \(e.lang.label) \(e.framework ?? "") \(e.cwd ?? "")"
                .localizedCaseInsensitiveContains(search))
        }
        switch sort {
        case .port: return list.sorted { ($0.ports.first ?? 0) < ($1.ports.first ?? 0) }
        case .name: return list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .lang: return list.sorted { ($0.lang.label, $0.ports.first ?? 0) < ($1.lang.label, $1.ports.first ?? 0) }
        }
    }
    var isFiltering: Bool { category != .all || onlyExposed || !search.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            header
            filterBar
            Divider()
            if ports.entries.isEmpty && ports.loading {
                Spacer(); ProgressView("جاري البحث عن البورتات…"); Spacer()
            } else if filtered.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.circle").font(.system(size: 40)).foregroundStyle(.green)
                    Text(isFiltering ? "ما فيه شي يطابق الفلتر" : "ما فيه بورتات مفتوحة 👌").foregroundStyle(.secondary)
                    if isFiltering { Button("امسح الفلاتر") { clearFilters() } }
                }
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(filtered) { e in
                            PortRow(entry: e) { confirm = [e]; showConfirm = true }
                            if e.id != filtered.last?.id { Divider().padding(.leading, 60) }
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
        .task { await ports.refresh() }
        .confirmationDialog(confirmTitle, isPresented: $showConfirm, titleVisibility: .visible) {
            Button("اقفل", role: .destructive) { Task { await ports.close(confirm) } }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text(confirm.map { "\($0.name) — \($0.ports.map(String.init).joined(separator: "، "))" }.joined(separator: "\n")
                 + "\n\nأي شغل ما حفظته في هالبرامج ممكن يضيع.")
        }
    }

    var confirmTitle: String {
        confirm.count == 1 ? "تقفل \(confirm[0].name)؟" : "تقفل \(confirm.count) برامج؟"
    }

    var filterBar: some View {
        VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 12) {
            Picker("", selection: $category) {
                ForEach(PortCategory.allCases.reversed()) { c in
                    Text(c == .all ? c.label : "\(c.label) (\(String(ports.entries.filter { PortCategory.of($0) == c }.count)))").tag(c)
                }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Spacer()
        }
        HStack(spacing: 12) {
            Picker("الترتيب:", selection: $sort) {
                ForEach(PortSort.allCases) { Text($0.label).tag($0) }
            }
            .fixedSize()
            Toggle("المفتوح للشبكة بس", isOn: $onlyExposed).toggleStyle(.checkbox).fixedSize()
                .help("البرامج اللي يقدر أي جهاز على نفس الواي فاي يوصل لها")
            Spacer()
            TextField("بحث: بورت، اسم، لغة…", text: $search)
                .textFieldStyle(.roundedBorder).frame(minWidth: 120, maxWidth: 170)
            if isFiltering {
                Button { clearFilters() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless).help("امسح الفلاتر")
            }
        }
        }
        .padding(.horizontal, 18).padding(.bottom, 12)
    }

    func clearFilters() { category = .all; onlyExposed = false; search = "" }

    var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "network").font(.system(size: 30)).foregroundStyle(.blue.gradient)
            VStack(alignment: .leading, spacing: 4) {
                Text("البورتات المفتوحة").font(.title2.bold())
                Text("كل برنامج فاتح بورت في جهازك: إيش هو، بأي لغة، ومن أي مجلد. حدّد اللي تبي وقفّله.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button { Task { await ports.refresh() } } label: {
                if ports.loading { ProgressView().controlSize(.small) }
                else { Label("تحديث", systemImage: "arrow.clockwise") }
            }
            .disabled(ports.loading || ports.busy)
            .keyboardShortcut("r")
        }
        .padding(18)
    }

    var bottomBar: some View {
        let closable = filtered.filter(\.canClose)
        // only what's on screen counts: a row hidden by the filter or search is never closed
        let sel = closable.filter(\.selected)
        return HStack(spacing: 14) {
            if ports.busy {
                ProgressView().controlSize(.small); Text("جاري القفل…")
            } else if let r = ports.lastResult {
                Label(r, systemImage: "checkmark.seal.fill").foregroundStyle(.green)
            } else {
                Text("\(String(closable.count)) برنامج فاتح بورت").foregroundStyle(.secondary)
            }
            Toggle("أظهر برامج النظام", isOn: $showSystem).toggleStyle(.checkbox)
            Spacer()
            Button(sel.count == closable.count && !closable.isEmpty ? "إلغاء التحديد" : "حدّد الكل") {
                ports.select(only: sel.count == closable.count ? [] : Set(closable.map(\.id)))
            }
            .disabled(closable.isEmpty || ports.busy)
            Button(role: .destructive) { confirm = closable; showConfirm = true } label: {
                Label("اقفل الكل", systemImage: "xmark.octagon")
            }
            .disabled(closable.isEmpty || ports.busy)
            Button { confirm = sel; showConfirm = true } label: {
                Label("اقفل المحدد (\(String(sel.count)))", systemImage: "xmark.circle.fill").padding(.horizontal, 4)
            }
            .buttonStyle(.borderedProminent).tint(.red).controlSize(.large)
            .disabled(sel.isEmpty || ports.busy)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(.bar)
    }
}

struct PortRow: View {
    @EnvironmentObject var ports: PortStore
    let entry: PortEntry
    let onClose: () -> Void
    @State private var info = false

    var body: some View {
        HStack(spacing: 12) {
            Toggle("", isOn: Binding(get: { entry.selected }, set: { ports.setSelected(entry.id, $0) }))
                .toggleStyle(.checkbox).labelsHidden()
                .disabled(!entry.canClose || ports.busy)
                .frame(width: 18)

            icon.frame(width: 32, height: 32)

            // the port numbers, big
            VStack(spacing: 2) {
                ForEach(entry.ports.prefix(3), id: \.self) { p in
                    Text(verbatim: String(p)).font(.system(.title3, design: .monospaced).bold())
                }
                if entry.ports.count > 3 { Text("+\(entry.ports.count - 3)").font(.caption2).foregroundStyle(.secondary) }
            }
            .frame(width: 70)
            .environment(\.layoutDirection, .leftToRight)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(entry.name).fontWeight(.semibold).lineLimit(1)
                    tag(entry.lang.label, entry.lang.color)
                    if let fw = entry.framework, fw != entry.lang.label { tag(fw, .blue) }
                    if entry.exposed {
                        tag("مفتوح للشبكة", .red)
                            .help("أي جهاز على نفس الشبكة (واي فاي) يقدر يوصل له. البقية مفتوحة لجهازك بس.")
                    }
                }
                if let cwd = entry.cwd {
                    PathText(tilde(cwd)).font(.caption).foregroundStyle(.secondary)
                } else {
                    PathText(entry.command).font(.caption).foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 8)

            StatusBadge(status: entry.status)
            if let pid = entry.pid {
                Text(verbatim: "PID \(pid)").font(.caption2.monospaced()).foregroundStyle(.tertiary)
            }

            Button { info.toggle() } label: { Image(systemName: "info.circle") }
                .buttonStyle(.borderless).help("التفاصيل")
                .popover(isPresented: $info, arrowEdge: .bottom) {
                    PortInfo(entry: entry).environment(\.layoutDirection, .rightToLeft)
                }
            if let p = entry.ports.first {
                Button { NSWorkspace.shared.open(URL(string: "http://localhost:\(p)")!) } label: {
                    Image(systemName: "safari")
                }
                .buttonStyle(.borderless).help("افتح localhost:\(p) في المتصفح")
            }
            if let cwd = entry.cwd {
                Button { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: cwd) } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.borderless).help("افتح مجلد المشروع")
            } else { Image(systemName: "folder").opacity(0) }
            Button(action: onClose) { Image(systemName: "xmark.circle.fill").foregroundStyle(entry.canClose ? .red : .gray) }
                .buttonStyle(.borderless).help(entry.canClose ? "اقفله" : "تابع للنظام")
                .disabled(!entry.canClose || ports.busy)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture { if entry.canClose && !ports.busy { ports.setSelected(entry.id, !entry.selected) } }
        .opacity(entry.isSystem ? 0.6 : entry.status == .working ? 0.5 : 1)
    }

    @ViewBuilder var icon: some View {
        if let path = entry.appBundle ?? entry.exePath, entry.appBundle != nil {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable()
        } else {
            Image(systemName: entry.lang.icon).font(.title3).foregroundStyle(entry.lang.color)
                .frame(width: 32, height: 32)
                .background(entry.lang.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    func tag(_ s: String, _ c: Color) -> some View {
        Text(s).font(.caption2.bold())
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(c.opacity(0.15), in: Capsule())
            .foregroundStyle(c)
    }
}

struct PortInfo: View {
    let entry: PortEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(entry.name).font(.headline)
            row("البورتات", entry.ports.map(String.init).joined(separator: "، "))
            row("اللغة / النوع", [entry.lang.label, entry.framework].compactMap { $0 }.joined(separator: " — "))
            row("مين يقدر يوصل له؟", entry.exposed
                ? "أي جهاز على نفس الشبكة (مفتوح للشبكة)."
                : "جهازك بس (localhost).")
            if let cwd = entry.cwd { code("المجلد", tilde(cwd)) }
            code("الأمر", entry.command)
            if let pid = entry.pid { code("PID", String(pid)) }
            row("لو قفلته", entry.isSystem
                ? "هذا تابع لنظام macOS (مثل AirPlay) — ما نقفله."
                : entry.howItCloses)
        }
        .padding(16)
        .frame(width: 380, alignment: .leading)
    }

    func row(_ t: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(t).font(.caption.bold()).foregroundStyle(.secondary)
            Text(v).fixedSize(horizontal: false, vertical: true)
        }
    }
    func code(_ t: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(t).font(.caption.bold()).foregroundStyle(.secondary)
            Text(v).font(.caption.monospaced()).textSelection(.enabled).lineLimit(6)
                .environment(\.layoutDirection, .leftToRight)
        }
    }
}

enum PortCategory: String, CaseIterable, Identifiable {
    case all, dev, database, docker, apps, other, system
    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: "الكل"
        case .dev: "سيرفرات تطوير"
        case .database: "قواعد بيانات"
        case .docker: "Docker"
        case .apps: "تطبيقات"
        case .other: "أخرى"
        case .system: "النظام"
        }
    }
    static func of(_ e: PortEntry) -> PortCategory {
        if e.isSystem { return .system }
        if case .docker = e.owner { return [.postgres, .mysql, .redis, .mongo].contains(e.lang) ? .database : .docker }
        switch e.lang {
        case .node, .python, .ruby, .java, .php, .go, .dotnet, .rust, .nginx: return .dev
        case .postgres, .mysql, .redis, .mongo: return .database
        case .docker: return .docker
        case .app: return .apps
        default: return .other
        }
    }
}

enum PortSort: String, CaseIterable, Identifiable {
    case port, name, lang
    var id: String { rawValue }
    var label: String {
        switch self {
        case .port: "رقم البورت"
        case .name: "الاسم"
        case .lang: "اللغة"
        }
    }
}
