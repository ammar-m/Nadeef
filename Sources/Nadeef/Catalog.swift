import Foundation

/// Everything the app knows how to clean, with a plain-language explanation for each.
enum Catalog {
    static let h = Shell.home

    /// <flutter sdk>/bin/cache, found by following the `flutter` command.
    static let flutterSDKCache: String? = {
        let r = Shell.bash("f=$(command -v flutter) || exit 1; d=$(cd \"$(dirname \"$(readlink -f \"$f\")\")\" && pwd); echo \"$d/cache\"")
        let p = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
        return r.code == 0 && Shell.exists(p) ? p : nil
    }()

    static func fixed() -> [CleanItem] {
        [
            // ------------------------------------------------ آمن تماماً
            CleanItem(id: "chrome", title: "كاش متصفح Chrome",
                      what: "صفحات وصور يحفظها Chrome عشان يفتح المواقع أسرع.",
                      effect: "ما تخسر شي. حساباتك وكلمات المرور والإشارات المرجعية ما تنلمس. المواقع تفتح أبطأ شوي أول مرة بس.",
                      icon: "globe", section: .caches, safety: .safe,
                      action: .clearDir(h + "/Library/Caches/Google")),
            CleanItem(id: "logs", title: "سجلات التطبيقات (Logs)",
                      what: "ملفات نصية تكتبها التطبيقات عن نشاطها وأخطائها.",
                      effect: "ما تخسر شي. التطبيقات تكتب سجلات جديدة.",
                      icon: "doc.text", section: .caches, safety: .safe,
                      action: .clearDir(h + "/Library/Logs")),
            CleanItem(id: "npm", title: "كاش npm",
                      what: "نسخ محفوظة من حزم JavaScript اللي نزلتها قبل.",
                      effect: "مشاريعك ما تتأثر. npm install ينزل الحزمة من جديد إذا احتاجها.",
                      icon: "shippingbox", section: .caches, safety: .safe,
                      action: .tool(["npm", "cache", "clean", "--force"]), sizePath: h + "/.npm/_cacache"),
            CleanItem(id: "npx", title: "حزم npx المؤقتة",
                      what: "أدوات شغّلتها مرة وحدة بـ npx وانحفظت.",
                      effect: "ما تخسر شي. npx ينزلها مرة ثانية لو شغلتها.",
                      icon: "terminal", section: .caches, safety: .safe,
                      action: .clearDir(h + "/.npm/_npx")),
            CleanItem(id: "pnpm", title: "مخزن pnpm (غير المستخدم)",
                      what: "حزم في مخزن pnpm ما يستخدمها أي مشروع حالياً.",
                      effect: "يحذف بس الحزم اليتيمة. المشاريع الحالية ما تتأثر.",
                      icon: "shippingbox", section: .caches, safety: .safe,
                      action: .tool(["pnpm", "store", "prune"])),
            CleanItem(id: "yarn", title: "كاش Yarn",
                      what: "نسخ محفوظة من حزم Yarn.",
                      effect: "ما تخسر شي. yarn install ينزلها من جديد.",
                      icon: "shippingbox", section: .caches, safety: .safe,
                      action: .tool(["yarn", "cache", "clean"]), sizePath: h + "/Library/Caches/Yarn"),
            CleanItem(id: "pip", title: "كاش pip (بايثون)",
                      what: "ملفات حزم بايثون اللي نزلتها قبل.",
                      effect: "ما تخسر شي. pip install ينزلها من جديد.",
                      icon: "chevron.left.forwardslash.chevron.right", section: .caches, safety: .safe,
                      action: .tool(["pip3", "cache", "purge"]), sizePath: h + "/Library/Caches/pip"),
            CleanItem(id: "uv", title: "كاش uv (بايثون)",
                      what: "حزم بايثون محفوظة عند أداة uv.",
                      effect: "ما تخسر شي. uv ينزلها من جديد وقت الحاجة.",
                      icon: "chevron.left.forwardslash.chevron.right", section: .caches, safety: .safe,
                      action: .tool(["uv", "cache", "clean"]), sizePath: h + "/.cache/uv"),
            CleanItem(id: "composer", title: "كاش Composer (PHP)",
                      what: "حزم PHP محفوظة.",
                      effect: "ما تخسر شي. composer install ينزلها من جديد.",
                      icon: "chevron.left.forwardslash.chevron.right", section: .caches, safety: .safe,
                      action: .tool(["composer", "clear-cache"]),
                      sizePath: Shell.exists(h + "/Library/Caches/composer") ? h + "/Library/Caches/composer" : h + "/.composer/cache"),
            CleanItem(id: "ts", title: "كاش TypeScript",
                      what: "تعريفات أنواع ينزلها محرر الكود تلقائياً.",
                      effect: "ما تخسر شي. المحرر ينزلها من جديد.",
                      icon: "curlybraces", section: .caches, safety: .safe,
                      action: .clearDir(h + "/Library/Caches/typescript")),
            CleanItem(id: "nodegyp", title: "كاش node-gyp",
                      what: "ملفات تحتاجها بعض حزم Node عشان تتبنى.",
                      effect: "ما تخسر شي. تنزل من جديد وقت الحاجة.",
                      icon: "hammer", section: .caches, safety: .safe,
                      action: .clearDir(h + "/Library/Caches/node-gyp")),
            CleanItem(id: "sims", title: "محاكيات iPhone الخربانة",
                      what: "أجهزة محاكاة لإصدارات iOS ما عادت موجودة عندك، وما تشتغل أصلاً.",
                      effect: "ما تخسر شي. المحاكيات الشغالة ما تنلمس.",
                      icon: "iphone.slash", section: .caches, safety: .safe,
                      action: .tool(["xcrun", "simctl", "delete", "unavailable"])),

            // ------------------------------------------------ يتنزّل من جديد
            CleanItem(id: "derived", title: "Xcode DerivedData",
                      what: "ملفات البناء المؤقتة لمشاريع Xcode.",
                      effect: "مشاريعك ما تتأثر. أول Build بعدها ياخذ وقت أطول.",
                      icon: "hammer.circle", section: .rebuild, safety: .rebuild,
                      action: .clearDir(h + "/Library/Developer/Xcode/DerivedData")),
            CleanItem(id: "devicesupport", title: "ملفات دعم أجهزة iPhone",
                      what: "ملفات ينزلها Xcode لكل إصدار iOS لما توصل جوالك.",
                      effect: "تنزل تلقائياً لما توصل الجوال مرة ثانية (تاخذ دقائق).",
                      icon: "cable.connector", section: .rebuild, safety: .rebuild,
                      action: .clearDir(h + "/Library/Developer/Xcode/iOS DeviceSupport")),
            CleanItem(id: "playwright", title: "متصفحات Playwright",
                      what: "نسخ Chrome وFirefox وWebKit تستخدمها اختبارات Playwright.",
                      effect: "تنزل من جديد بـ npx playwright install لما تحتاجها.",
                      icon: "theatermasks", section: .rebuild, safety: .rebuild,
                      action: .clearDir(h + "/Library/Caches/ms-playwright")),
            CleanItem(id: "playwright-go", title: "متصفحات Playwright (Go)",
                      what: "نفس اللي فوق لنسخة Go.",
                      effect: "تنزل من جديد وقت الحاجة.",
                      icon: "theatermasks", section: .rebuild, safety: .rebuild,
                      action: .clearDir(h + "/Library/Caches/ms-playwright-go")),
            CleanItem(id: "puppeteer", title: "متصفحات Puppeteer",
                      what: "نسخة Chrome تستخدمها أداة Puppeteer.",
                      effect: "تنزل من جديد أول ما تشغل Puppeteer.",
                      icon: "theatermasks", section: .rebuild, safety: .rebuild,
                      action: .clearDir(h + "/.cache/puppeteer")),
            CleanItem(id: "brew", title: "Homebrew: نسخ قديمة وملفات تثبيت",
                      what: "نسخ قديمة من البرامج وملفات التنزيل اللي ثبّتها Homebrew.",
                      effect: "البرامج الحالية ما تتأثر. بس ما تقدر ترجع لنسخة قديمة بدون تنزيل.",
                      icon: "mug", section: .rebuild, safety: .rebuild,
                      action: .tool(["brew", "cleanup", "-s", "--prune=all"])),
            CleanItem(id: "pods", title: "كاش CocoaPods",
                      what: "مكتبات iOS محفوظة.",
                      effect: "pod install ينزلها من جديد (أبطأ أول مرة).",
                      icon: "shippingbox", section: .rebuild, safety: .rebuild,
                      action: .tool(["pod", "cache", "clean", "--all"]), sizePath: h + "/Library/Caches/CocoaPods"),
            CleanItem(id: "gradle", title: "كاش Gradle (أندرويد)",
                      what: "مكتبات وملفات بناء مشاريع أندرويد.",
                      effect: "أول Build أندرويد بعدها ينزل المكتبات من جديد.",
                      icon: "a.circle", section: .rebuild, safety: .rebuild,
                      action: .clearDir(h + "/.gradle/caches")),
            CleanItem(id: "pubcache", title: "كاش Flutter / Dart (pub cache)",
                      what: "كل الحزم اللي نزلتها مشاريع Flutter وDart (من pub.dev).",
                      effect: "مشاريعك ما تتأثر. أول flutter pub get بعدها ينزل الحزم من جديد (ياخذ وقت).",
                      icon: "bird", section: .rebuild, safety: .rebuild,
                      action: .tool(["dart", "pub", "cache", "clean", "--force"]), sizePath: h + "/.pub-cache"),
            CleanItem(id: "flutter-sdk-cache", title: "ملفات Flutter SDK المنزّلة",
                      what: "أدوات ومحركات ينزلها Flutter لكل منصة (iOS وأندرويد والويب).",
                      effect: "تنزل من جديد بـ flutter precache أو أول ما تبني. راجع قبل الحذف.",
                      icon: "bird", section: .review, safety: .review,
                      action: .revealOnly(Catalog.flutterSDKCache ?? h + "/.flutter-sdk-not-found")),
            CleanItem(id: "docker", title: "Docker: كاش البناء والصور بدون اسم",
                      what: "بقايا عمليات docker build وصور قديمة ما لها اسم.",
                      effect: "قواعد البيانات (volumes) والحاويات والصور اللي لها اسم ما تنلمس. البناء الجاي أبطأ.",
                      icon: "cube.box", section: .rebuild, safety: .rebuild,
                      action: .docker),

            // ------------------------------------------------ راجعه بنفسك
            CleanItem(id: "trash", title: "سلة المهملات",
                      what: "الملفات اللي حذفتها قبل وما زالت في السلة.",
                      effect: "إفراغ السلة نهائي — ما تقدر ترجع الملفات بعدها.",
                      icon: "trash", section: .review, safety: .review,
                      action: .emptyTrash),
            CleanItem(id: "archives", title: "Xcode Archives",
                      what: "نسخ التطبيقات اللي رفعتها للمتجر.",
                      effect: "فيها ملفات (dSYM) تحتاجها لقراءة تقارير الأعطال. احذف القديم جداً بس.",
                      icon: "archivebox", section: .review, safety: .review,
                      action: .revealOnly(h + "/Library/Developer/Xcode/Archives")),
            CleanItem(id: "coresim", title: "بيانات محاكيات iPhone",
                      what: "كل أجهزة المحاكاة وبياناتها.",
                      effect: "احذف الأجهزة اللي ما تحتاجها من Xcode ← Window ← Devices and Simulators.",
                      icon: "iphone", section: .review, safety: .review,
                      action: .revealOnly(h + "/Library/Developer/CoreSimulator")),
            CleanItem(id: "avd", title: "محاكيات أندرويد",
                      what: "أجهزة المحاكاة في Android Studio.",
                      effect: "احذف اللي ما تحتاجه من Android Studio ← Device Manager.",
                      icon: "candybarphone", section: .review, safety: .review,
                      action: .revealOnly(h + "/.android/avd")),
            CleanItem(id: "androidsdk", title: "Android SDK",
                      what: "أدوات تطوير أندرويد وإصداراته.",
                      effect: "احذف الإصدارات القديمة من Android Studio ← SDK Manager.",
                      icon: "a.square", section: .review, safety: .review,
                      action: .revealOnly(h + "/Library/Android")),
            CleanItem(id: "gradle-all", title: "مجلد Gradle كامل",
                      what: "كل ملفات Gradle (الكاش فوق جزء منه).",
                      effect: "فيه إعدادات وتوزيعات Gradle. راجع قبل الحذف.",
                      icon: "a.circle", section: .review, safety: .review,
                      action: .revealOnly(h + "/.gradle")),
            CleanItem(id: "expo", title: "مجلد Expo",
                      what: "ملفات أداة Expo لتطبيقات React Native.",
                      effect: "فيه تسجيل دخولك وإعداداتك. راجع قبل الحذف.",
                      icon: "atom", section: .review, safety: .review,
                      action: .revealOnly(h + "/.expo")),
            CleanItem(id: "nuget", title: "مجلد NuGet (.NET)",
                      what: "حزم .NET.",
                      effect: "تنزل من جديد، بس راجع قبل الحذف.",
                      icon: "shippingbox", section: .review, safety: .review,
                      action: .revealOnly(h + "/.nuget")),
            CleanItem(id: "chromeai", title: "نموذج الذكاء الاصطناعي في Chrome",
                      what: "نموذج ينزله Chrome لميزات الذكاء الاصطناعي.",
                      effect: "لو حذفته Chrome غالباً ينزله من جديد. أغلق Chrome قبل.",
                      icon: "brain", section: .review, safety: .review,
                      action: .revealOnly(h + "/Library/Application Support/Google/Chrome/OptGuideOnDeviceModel")),
        ]
    }

    /// Which items are ticked after a scan.
    static func defaultSelected(_ item: CleanItem) -> Bool {
        item.section == .caches || item.section == .rebuild
    }

    // ------------------------------------------------ dynamic scans

    static let artifactNames = ["node_modules", ".next", ".nuxt", ".turbo", ".parcel-cache", ".svelte-kit",
                                ".dart_tool", "Pods", ".gradle", ".venv", "venv", ".expo"]

    /// Same logic as cleanup-caches.sh: build outputs (10 MB+) in projects with no edits for $1 days.
    /// Prints "kb<TAB>path". Args: days, then the root folders.
    static let projectScanScript = #"""
    DAYS="$1"; shift
    NAMES="node_modules .next .nuxt .turbo .parcel-cache .svelte-kit .dart_tool Pods .gradle .venv venv .expo"
    STATUS=$(mktemp -t mc-status); trap 'rm -f "$STATUS"' EXIT
    untouched() {
      local hit
      hit=$(find "$1" -maxdepth 6 \
            \( -name node_modules -o -name .next -o -name .turbo -o -name .dart_tool -o -name Pods -o -name .venv \
               -o -name venv -o -name build -o -name dist -o -name .git -o -name .expo -o -name .gradle \) -prune \
            -o -type f -mtime -"$DAYS" -print -quit 2>/dev/null)
      [[ -z "$hit" ]]
    }
    expr=""; for n in $NAMES; do expr="$expr -o -name $n"; done; expr="${expr# -o }"
    for root in "$@"; do
      [[ -d "$root" ]] || continue
      find "$root" -maxdepth 7 -type d \( $expr \) -prune -print 2>/dev/null
      find "$root" -maxdepth 7 -type d -name build \( -path "*/ios/build" -o -path "*/android/app/build" \) -prune -print 2>/dev/null
      find "$root" -maxdepth 6 -name pubspec.yaml -not -path "*/node_modules/*" 2>/dev/null | while read -r p; do
        [[ -d "$(dirname "$p")/build" ]] && echo "$(dirname "$p")/build"
      done
    done | sort -u | awk '{ for (i in seen) if (index($0, i "/") == 1) next; seen[$0]=1; print }' | while read -r dir; do
      parent=$(dirname "$dir")
      case "$parent" in */ios|*/android/app) parent=$(dirname "$parent") ;; esac
      case "$parent" in */android) parent=$(dirname "$parent") ;; esac
      proj=$(git -C "$parent" rev-parse --show-toplevel 2>/dev/null || echo "$parent")
      verdict=$(grep -F -x -m1 -e "old	$proj" -e "new	$proj" "$STATUS" | cut -f1)
      if [[ -z "$verdict" ]]; then
        if untouched "$proj"; then verdict=old; else verdict=new; fi
        printf '%s\t%s\n' "$verdict" "$proj" >> "$STATUS"
      fi
      [[ "$verdict" == old ]] || continue
      kb=$(du -sk "$dir" 2>/dev/null | awk '{print $1}')
      [[ ${kb:-0} -ge 10240 ]] || continue
      printf '%s\t%s\t%s\n' "$kb" "$dir" "$proj"
    done | sort -rn
    """#

    /// Files over 500 MB in the given folders, plus installers in Downloads. Prints "bytes<TAB>path".
    /// Args: the folders to search. Only folders passed here are touched, so macOS only asks about those.
    static let bigFilesScript = #"""
    {
      find "$@" -type f -size +500M \
           -not -path "*/node_modules/*" -not -path "*/.turbo/*" -not -path "*/.git/*" \
           -exec stat -f '%z%t%N' {} + 2>/dev/null
      find "$HOME/Downloads" -maxdepth 2 -type f \( -iname '*.dmg' -o -iname '*.pkg' -o -iname '*.xip' -o -iname '*.iso' \) \
           -size +20M -exec stat -f '%z%t%N' {} + 2>/dev/null
    } | sort -u | sort -rn | head -40
    """#

    static func projectItem(kb: Int64, dir: String, project: String) -> CleanItem {
        let name = (project as NSString).lastPathComponent
        let folder = (dir as NSString).lastPathComponent
        let rel = dir.hasPrefix(project + "/") ? String(dir.dropFirst(project.count + 1)) : folder
        return CleanItem(id: "proj:" + dir, title: "\(name) — \(rel)",
                         what: tilde(dir),
                         effect: "مجلد يتبنى من جديد. لما ترجع للمشروع شغّل npm install أو pod install أو flutter pub get أو اللي يناسبه. ملفاتك ما تنلمس.",
                         icon: "folder", section: .projects, safety: .rebuild,
                         action: .deleteDir(dir), bytes: kb * 1024)
    }

    static func bigFileItem(bytes: Int64, path: String) -> CleanItem {
        let name = (path as NSString).lastPathComponent
        let ext = (name as NSString).pathExtension.lowercased()
        let installer = ["dmg", "pkg", "xip", "iso"].contains(ext)
        return CleanItem(id: "big:" + path, title: name,
                         what: tilde((path as NSString).deletingLastPathComponent),
                         effect: installer
                            ? "ملف تثبيت. إذا ثبّت البرنامج خلاص ما تحتاجه. ينتقل لسلة المهملات وتقدر ترجعه."
                            : "ملف كبير من ملفاتك. تأكد إنك ما تحتاجه. ينتقل لسلة المهملات وتقدر ترجعه.",
                         icon: installer ? "opticaldiscdrive" : "doc", section: .bigFiles, safety: .review,
                         action: .trashItem(path), bytes: bytes)
    }
}
