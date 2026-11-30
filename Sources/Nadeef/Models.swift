import SwiftUI

enum Safety: Int, CaseIterable {
    case safe, rebuild, review

    var label: String {
        switch self {
        case .safe: "آمن تماماً"
        case .rebuild: "يتنزّل من جديد"
        case .review: "راجعه بنفسك"
        }
    }
    var explain: String {
        switch self {
        case .safe: "كاش يرجع لحاله، ما تخسر أي شي."
        case .rebuild: "آمن، بس أول مرة تحتاجه ياخذ وقت ينزل أو يتبنى."
        case .review: "ممكن يكون مهم لك، فالقرار لك. الملفات تروح لسلة المهملات وتقدر ترجعها."
        }
    }
    var color: Color {
        switch self {
        case .safe: .green
        case .rebuild: .orange
        case .review: .red
        }
    }
}

enum Sec: String, CaseIterable, Identifiable {
    case caches, rebuild, projects, bigFiles, review
    var id: String { rawValue }

    var title: String {
        switch self {
        case .caches: "كاش وملفات مؤقتة"
        case .rebuild: "أشياء تنزل من جديد وقت الحاجة"
        case .projects: "مخلّفات مشاريع ما لمستها من فترة"
        case .bigFiles: "ملفات كبيرة وملفات تثبيت"
        case .review: "مجلدات كبيرة، قرارها لك"
        }
    }
    var shortTitle: String {
        switch self {
        case .caches: "الكاش"
        case .rebuild: "تنزل من جديد"
        case .projects: "المشاريع"
        case .bigFiles: "ملفات كبيرة"
        case .review: "للمراجعة"
        }
    }
    var subtitle: String {
        switch self {
        case .caches: "حذفها آمن 100%، الأدوات تعيد إنشاءها لحالها."
        case .rebuild: "آمن، بس الأداة تحتاج تنزّلها أو تبنيها مرة ثانية."
        case .projects: "node_modules وأخواتها. ترجع بـ npm install أو pod install أو flutter build."
        case .bigFiles: "ملفات أكبر من 500 ميجا، وملفات dmg/pkg في التنزيلات. تنتقل لسلة المهملات."
        case .review: "ما نحذفها تلقائياً. نفتحها لك في Finder وأنت تقرر."
        }
    }
    var icon: String {
        switch self {
        case .caches: "sparkles"
        case .rebuild: "arrow.down.circle"
        case .projects: "folder.badge.gearshape"
        case .bigFiles: "doc.zipper"
        case .review: "eye"
        }
    }
    var tint: Color {
        switch self {
        case .caches: .green
        case .rebuild: .orange
        case .projects: .blue
        case .bigFiles: .purple
        case .review: .red
        }
    }
}

enum Action {
    case clearDir(String)        // empty a cache folder (folder itself stays)
    case tool([String])          // the tool's own cleanup command
    case docker                  // build cache + untagged images
    case deleteDir(String)       // project build output, deleted for good
    case trashItem(String)       // moved to Trash, recoverable
    case emptyTrash
    case revealOnly(String)      // shown in Finder, never deleted

    var isSelectable: Bool {
        if case .revealOnly = self { return false }
        return true
    }
    var path: String? {
        switch self {
        case .clearDir(let p), .deleteDir(let p), .trashItem(let p), .revealOnly(let p): p
        case .emptyTrash: Shell.home + "/.Trash"
        default: nil
        }
    }
}

enum Status: Equatable {
    case idle, working, done(String), failed(String)
}

struct CleanItem: Identifiable {
    let id: String
    var title: String
    var what: String          // إيش هو
    var effect: String        // إيش يصير لو حذفته
    var icon: String
    var section: Sec
    var safety: Safety
    var action: Action
    var sizePath: String? = nil
    var bytes: Int64? = nil
    var note: String? = nil
    var present = true
    var selected = false
    var status: Status = .idle

    var revealPath: String? { sizePath ?? action.path }
}
