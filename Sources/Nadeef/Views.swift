import SwiftUI
import AppKit

struct CleanerView: View {
    @EnvironmentObject var store: Store
    @State private var confirm = false
    @State private var settings = false
    @AppStorage("cleanSec") private var secFilter = "all"
    @AppStorage("cleanSafety") private var safetyFilter = -1
    @AppStorage("cleanMin") private var minBytes = 0
    @AppStorage("cleanSort") private var sortBySize = true
    @State private var search = ""
    @State private var onlySelected = false

    var filter: CleanFilter {
        CleanFilter(search: search, safety: Safety(rawValue: safetyFilter), minBytes: Int64(minBytes),
                    sortBySize: sortBySize, onlySelected: onlySelected)
    }
    var isFiltering: Bool { filter.isActive || secFilter != "all" }

    var body: some View {
        VStack(spacing: 0) {
            Header(settings: $settings)
            filterBar
            Divider()
            ScrollView {
                VStack(spacing: 14) {
                    if !isFiltering { Legend() }
                    ForEach(Sec.allCases.filter { secFilter == "all" || $0.rawValue == secFilter }) {
                        SectionCard(sec: $0, filter: filter, hideWhenEmpty: isFiltering)
                    }
                    if isFiltering && Sec.allCases.allSatisfy({ filter.apply(store.visible($0)).isEmpty }) && !store.scanning {
                        VStack(spacing: 8) {
                            Text("ما فيه شي يطابق الفلتر").foregroundStyle(.secondary)
                            Button("امسح الفلاتر") { clearFilters() }
                        }
                        .padding(30)
                    }
                }
                .padding(18)
            }
            Divider()
            BottomBar(confirm: $confirm)
        }
        .frame(minWidth: 780, minHeight: 600)
        .task { if store.items.isEmpty { await store.scan() } }
        .sheet(isPresented: $confirm) {
            ConfirmSheet().environmentObject(store).environment(\.layoutDirection, .rightToLeft)
        }
        .sheet(isPresented: $settings) {
            SettingsSheet().environmentObject(store).environment(\.layoutDirection, .rightToLeft)
        }
    }

    var filterBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Picker("", selection: $secFilter) {
                    // segmented controls don't flip for Arabic, so the list is reversed by hand
                    ForEach((Sec.allCases.reversed().map { ($0.rawValue, $0.shortTitle) } + [("all", "الكل")]), id: \.0) { Text($0.1).tag($0.0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                TextField("بحث…", text: $search).textFieldStyle(.roundedBorder).frame(width: 180)
                if isFiltering {
                    Button { clearFilters() } label: { Label("امسح الفلاتر", systemImage: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                }
            }
            HStack(spacing: 16) {
                Picker("الأمان:", selection: $safetyFilter) {
                    Text("الكل").tag(-1)
                    ForEach(Safety.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                }
                .fixedSize()
                Picker("الحجم:", selection: $minBytes) {
                    Text("أي حجم").tag(0)
                    Text("أكبر من 100 MB").tag(100 * 1_048_576)
                    Text("أكبر من 1 GB").tag(1_073_741_824)
                }
                .fixedSize()
                Picker("الترتيب:", selection: $sortBySize) {
                    Text("الأكبر أول").tag(true)
                    Text("الاسم").tag(false)
                }
                .fixedSize()
                Toggle("المحدد بس", isOn: $onlySelected).toggleStyle(.checkbox).fixedSize()
                Spacer()
            }
        }
        .padding(.horizontal, 18).padding(.bottom, 12)
    }

    func clearFilters() {
        secFilter = "all"; safetyFilter = -1; minBytes = 0; search = ""; onlySelected = false
    }
}

/// What the cleaning tab's filter bar asks for.
struct CleanFilter {
    var search = ""
    var safety: Safety?
    var minBytes: Int64 = 0
    var sortBySize = true
    var onlySelected = false

    var isActive: Bool { !search.isEmpty || safety != nil || minBytes > 0 || onlySelected }

    func apply(_ items: [CleanItem]) -> [CleanItem] {
        let kept = items.filter { i in
            (safety == nil || i.safety == safety) &&
            (minBytes == 0 || (i.bytes ?? 0) >= minBytes) &&
            (!onlySelected || i.selected) &&
            (search.isEmpty || "\(i.title) \(i.what) \(i.action.path ?? "")".localizedCaseInsensitiveContains(search))
        }
        return sortBySize
            ? kept.sorted { ($0.bytes ?? -1) > ($1.bytes ?? -1) }
            : kept.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }
}

// ------------------------------------------------ header

struct Header: View {
    @EnvironmentObject var store: Store
    @Binding var settings: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text("نظيف — منظّف الماك").font(.title2.bold())
                Text("حدّد اللي تبي تنظفه. كل عنصر عليه شرح: اضغط ⓘ عشان تعرف إيش هو وإيش يصير لو حذفته.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            DiskGauge()
            Button { Task { await store.scan() } } label: {
                Label("إعادة الفحص", systemImage: "arrow.clockwise")
            }
            .disabled(store.scanning || store.cleaning)
            Button { settings = true } label: { Image(systemName: "gearshape") }
                .help("الإعدادات")
        }
        .padding(18)
    }
}

struct DiskGauge: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let used = Double(max(0, store.totalBytes - store.freeBytes))
        let total = Double(max(1, store.totalBytes))
        VStack(alignment: .leading, spacing: 4) {
            Text("المساحة الفاضية: \(human(store.freeBytes))").font(.callout.bold())
            ProgressView(value: used, total: total)
                .tint(used / total > 0.9 ? .red : used / total > 0.75 ? .orange : .blue)
                .frame(width: 180)
            Text("من \(human(store.totalBytes))").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

struct Legend: View {
    var body: some View {
        HStack(spacing: 10) {
            ForEach(Safety.allCases, id: \.rawValue) { s in
                HStack(alignment: .top, spacing: 6) {
                    Circle().fill(s.color).frame(width: 9, height: 9).padding(.top, 4)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.label).font(.caption.bold())
                        Text(s.explain).font(.caption2).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(s.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }
}

// ------------------------------------------------ sections

struct SectionCard: View {
    @EnvironmentObject var store: Store
    let sec: Sec
    var filter = CleanFilter()
    var hideWhenEmpty = false
    @State private var expanded = true

    var loading: Bool {
        (sec == .projects || sec == .bigFiles) ? store.scanningFiles : store.scanning
    }

    var body: some View {
        let items = filter.apply(store.visible(sec))
        let selectable = items.filter { $0.action.isSelectable }
        let total = items.reduce(Int64(0)) { $0 + ($1.bytes ?? 0) }
        let allOn = !selectable.isEmpty && selectable.allSatisfy(\.selected)

        if hideWhenEmpty && items.isEmpty && !loading { EmptyView() } else {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: sec.icon).font(.title2).foregroundStyle(sec.tint).frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(sec.title).font(.headline)
                    Text(sec.subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                else { Text(human(total)).font(.headline.monospacedDigit()).foregroundStyle(.secondary) }
                if !selectable.isEmpty {
                    Button(allOn ? "إلغاء الكل" : "حدّد الكل") {
                        for i in selectable { store.setSelected(i.id, !allOn) }
                    }
                        .controlSize(.small)
                }
                Button { withAnimation { expanded.toggle() } } label: {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                }
                .buttonStyle(.borderless)
            }
            .padding(14)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation { expanded.toggle() } }

            if expanded {
                Divider()
                if items.isEmpty {
                    Text(loading ? "جاري الفحص…" : emptyText)
                        .font(.callout).foregroundStyle(.secondary).padding(14)
                } else {
                    ForEach(items) { item in
                        ItemRow(item: item)
                        if item.id != items.last?.id { Divider().padding(.leading, 54) }
                    }
                }
            }
        }
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.quaternary))
        }
    }

    var emptyText: String {
        switch sec {
        case .projects: "ما فيه مشاريع قديمة فيها مخلّفات كبيرة 👌 (تقدر تغيّر المدة والمجلدات من الإعدادات)"
        case .bigFiles: store.scanPersonal ? "ما فيه ملفات كبيرة 👌"
            : "ما فيه ملفات كبيرة في التنزيلات 👌 (سطح المكتب والمستندات تقدر تفعّلها من الإعدادات)"
        default: "نظيف 👌"
        }
    }
}

struct ItemRow: View {
    @EnvironmentObject var store: Store
    let item: CleanItem
    @State private var info = false

    var body: some View {
        HStack(spacing: 12) {
            if item.action.isSelectable {
                Toggle("", isOn: Binding(get: { item.selected }, set: { store.setSelected(item.id, $0) }))
                    .toggleStyle(.checkbox).labelsHidden()
                    .disabled(store.cleaning)
                    .frame(width: 18)
            } else {
                Image(systemName: "eye").foregroundStyle(.tertiary).frame(width: 18)
                    .help("هذا للعرض بس، ما ينحذف تلقائياً")
            }
            Image(systemName: item.icon).font(.title3).foregroundStyle(item.safety.color).frame(width: 26)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Pill(safety: item.safety)
                }
                if item.section == .projects || item.section == .bigFiles {
                    PathText(item.what).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(item.what).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 8)

            StatusBadge(status: item.status)
            VStack(alignment: .trailing, spacing: 1) {
                Text(item.bytes.map(human) ?? "—").font(.callout.monospacedDigit())
                    .foregroundStyle((item.bytes ?? 0) >= 1_073_741_824 ? .primary : .secondary)
                if let n = item.note { Text(n).font(.caption2).foregroundStyle(.tertiary) }
            }
            .frame(minWidth: 70, alignment: .trailing)

            Button { info.toggle() } label: { Image(systemName: "info.circle") }
                .buttonStyle(.borderless).help("إيش هذا؟")
                .popover(isPresented: $info, arrowEdge: .bottom) {
                    InfoPopover(item: item).environment(\.layoutDirection, .rightToLeft)
                }
            if let p = item.revealPath, Shell.exists(p) {
                Button { reveal(p) } label: { Image(systemName: "folder") }
                    .buttonStyle(.borderless).help("افتح في Finder")
            } else {
                Image(systemName: "folder").opacity(0)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .contentShape(Rectangle())
        .onTapGesture {
            if item.action.isSelectable && !store.cleaning { store.setSelected(item.id, !item.selected) }
        }
        .opacity(item.status == .working ? 0.6 : 1)
    }

    func reveal(_ path: String) {
        NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "")
    }
}

struct Pill: View {
    let safety: Safety
    var body: some View {
        Text(safety.label)
            .font(.caption2.bold())
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(safety.color.opacity(0.15), in: Capsule())
            .foregroundStyle(safety.color)
    }
}

struct StatusBadge: View {
    let status: Status
    var body: some View {
        switch status {
        case .idle: EmptyView()
        case .working: ProgressView().controlSize(.small)
        case .done(let s): Label(s, systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
        case .failed(let s): Label(s, systemImage: "exclamationmark.triangle.fill").font(.caption)
                .foregroundStyle(.red).lineLimit(1).help(s)
        }
    }
}

/// Paths are left-to-right text; keep them readable inside the Arabic layout.
struct PathText: View {
    let path: String
    init(_ path: String) { self.path = path }
    var body: some View {
        Text("\u{200E}" + path).lineLimit(1).truncationMode(.head)
            .environment(\.layoutDirection, .leftToRight)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

struct InfoPopover: View {
    let item: CleanItem
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: item.icon).foregroundStyle(item.safety.color)
                Text(item.title).font(.headline)
            }
            Pill(safety: item.safety)
            block("إيش هو؟", item.section == .projects || item.section == .bigFiles
                  ? (item.section == .projects ? "مجلد بناء (مكتبات أو ملفات مولّدة) داخل مشروع ما عدّلته من فترة." : "ملف كبير في جهازك.")
                  : item.what)
            block("إيش يصير لو حذفته؟", item.effect)
            if let p = item.revealPath {
                VStack(alignment: .leading, spacing: 4) {
                    Text("المكان").font(.caption.bold()).foregroundStyle(.secondary)
                    Text(tilde(p)).font(.caption.monospaced()).textSelection(.enabled)
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
            if case .tool(let cmd) = item.action {
                VStack(alignment: .leading, spacing: 4) {
                    Text("الأمر اللي ينشغّل").font(.caption.bold()).foregroundStyle(.secondary)
                    Text(cmd.joined(separator: " ")).font(.caption.monospaced()).textSelection(.enabled)
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
        }
        .padding(16)
        .frame(width: 340, alignment: .leading)
    }

    func block(_ t: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(t).font(.caption.bold()).foregroundStyle(.secondary)
            Text(body).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// ------------------------------------------------ bottom bar & sheets

struct BottomBar: View {
    @EnvironmentObject var store: Store
    @Binding var confirm: Bool

    var body: some View {
        HStack(spacing: 14) {
            if store.cleaning {
                ProgressView().controlSize(.small)
                Text("جاري التنظيف: \(store.cleaningTitle)").lineLimit(1)
            } else if let r = store.lastResult {
                Label(r, systemImage: "checkmark.seal.fill").foregroundStyle(.green).lineLimit(2)
            } else if store.scanning {
                ProgressView().controlSize(.small)
                Text("جاري فحص الجهاز…")
            }
            Spacer()
            Button("اختيار الموصى به") { store.selectRecommended() }
                .help("يحدد الأخضر والبرتقالي بس")
                .disabled(store.cleaning)
            VStack(alignment: .trailing, spacing: 0) {
                Text("المحدد: \(store.selectedItems.count) عنصر").font(.caption).foregroundStyle(.secondary)
                Text(human(store.selectedBytes)).font(.title3.bold().monospacedDigit())
            }
            Button { confirm = true } label: {
                Label("نظّف المحدد", systemImage: "sparkles").padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(store.selectedItems.isEmpty || store.cleaning || store.scanning)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(.bar)
    }
}

struct ConfirmSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss

    var body: some View {
        let items = store.selectedItems
        let permanent = items.filter { if case .trashItem = $0.action { return false }; return true }
        let toTrash = items.filter { if case .trashItem = $0.action { return true }; return false }
        let emptiesTrash = items.contains { if case .emptyTrash = $0.action { return true }; return false }

        VStack(alignment: .leading, spacing: 14) {
            Text("متأكد؟").font(.title2.bold())
            Text("بننظف \(items.count) عنصر، تقريباً \(human(store.selectedBytes)).").foregroundStyle(.secondary)

            List {
                if !permanent.isEmpty {
                    Section("ينحذف نهائياً (يرجع لحاله أو يتنزل من جديد)") {
                        ForEach(permanent) { row($0) }
                    }
                }
                if !toTrash.isEmpty {
                    Section("ينتقل لسلة المهملات (تقدر ترجعه)") {
                        ForEach(toTrash) { row($0) }
                    }
                }
            }
            .frame(minHeight: 260)

            if emptiesTrash {
                Label("اخترت إفراغ سلة المهملات: اللي فيها ينحذف نهائياً.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red).font(.callout)
            }
            Label("ملفاتك الشخصية وقواعد بيانات Docker ما تنلمس.", systemImage: "lock.shield")
                .font(.callout).foregroundStyle(.secondary)

            HStack {
                Spacer()
                Button("إلغاء") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("نظّف الآن") {
                    dismiss()
                    Task { await store.clean() }
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 560, height: 560)
    }

    func row(_ i: CleanItem) -> some View {
        HStack {
            Circle().fill(i.safety.color).frame(width: 8, height: 8)
            Text(i.title).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(i.bytes.map(human) ?? "—").monospacedDigit().foregroundStyle(.secondary)
        }
    }
}

struct SettingsSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State private var weekly = Schedule.isOn
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("الإعدادات").font(.title2.bold())

            GroupBox("المشاريع القديمة") {
                VStack(alignment: .leading, spacing: 10) {
                    Stepper(value: $store.days, in: 7...365, step: 7) {
                        Text("المشروع يعتبر قديم إذا ما عدّلته من \(store.days) يوم")
                    }
                    Text("المجلدات اللي ندوّر فيها على مشاريعك:").font(.callout)
                    ForEach(store.roots, id: \.self) { r in
                        HStack {
                            Image(systemName: "folder").foregroundStyle(.blue)
                            PathText(tilde(r))
                            Button { store.roots.removeAll { $0 == r } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                        }
                    }
                    Button { addRoot() } label: { Label("أضف مجلد", systemImage: "plus") }
                }
                .padding(6).frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("تنظيف تلقائي") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("نظّف الكاش الآمن تلقائياً كل جمعة الساعة 11 الصبح", isOn: $weekly)
                        .onChange(of: weekly) { _, on in
                            do { if on { try Schedule.enable() } else { Schedule.disable() }; error = nil }
                            catch { self.error = error.localizedDescription; weekly = Schedule.isOn }
                        }
                    Text("ينظف الأخضر والبرتقالي بس (مو المشاريع ولا ملفاتك)، ويطلع لك إشعار بالنتيجة.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let e = error { Text(e).font(.caption).foregroundStyle(.red) }
                    Button("افتح مجلد التقارير") {
                        try? FileManager.default.createDirectory(atPath: Schedule.reportsDir, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(URL(fileURLWithPath: Schedule.reportsDir))
                    }
                }
                .padding(6).frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("الصلاحيات") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("عشان ما يسألك عن التنزيلات والمستندات وسطح المكتب كل شوي، أعطه «الوصول الكامل للقرص» مرة وحدة. بعدها يقدر بعد يحسب حجم سلة المهملات.")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    Text("الإعدادات تنفتح ← فعّل «Nadeef» (أو اضغط + واختره من مجلد التطبيقات) ← أعد فتح التطبيق.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button { Store.openFullDiskAccessSettings() } label: {
                            Label("افتح إعدادات الوصول الكامل للقرص", systemImage: "lock.open")
                        }
                        if Store.hasFullDiskAccess {
                            Label("مفعّل", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                    }
                    Divider()
                    Toggle("دوّر على الملفات الكبيرة في سطح المكتب والمستندات والأفلام بعد", isOn: $store.scanPersonal)
                    Text("مطفي: نفحص التنزيلات بس، وما نلمس مجلداتك الشخصية أبداً.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(6).frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack {
                Spacer()
                Button("تم") {
                    dismiss()
                    Task { await store.scan() }
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 520)
    }

    func addRoot() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "أضف"
        if panel.runModal() == .OK {
            let new = panel.urls.map(\.path).filter { !store.roots.contains($0) }
            store.roots += new
        }
    }
}
