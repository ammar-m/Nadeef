<div align="center">

<img src="assets/icon.png" width="128" alt="Nadeef icon">

# Nadeef · نظيف

**منظّف الماك للمطوّرين — تنظيف، استهلاك، وبورتات، في تطبيق واحد عربي وواضح.**

A native macOS app (SwiftUI, Arabic UI) that cleans developer caches safely,
shows what's eating your CPU and RAM, and lists every open port so you can close it.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue) ![Swift 5.9](https://img.shields.io/badge/Swift-5.9-orange) ![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-lightgrey)

</div>

---

## إيش يسوي؟

التطبيق فيه ثلاث تابات:

### 🧹 التنظيف
يفحص جهازك ويعرض كل شي ينفع ينحذف، **مع شرح لكل عنصر**: إيش هو؟ وإيش يصير لو حذفته؟

كل عنصر له لون يوضح درجة أمانه:

| اللون | المعنى | أمثلة |
|---|---|---|
| 🟢 آمن تماماً | كاش يرجع لحاله، ما تخسر شي | كاش Chrome و npm و pip و uv و Yarn و pnpm و Composer و TypeScript، والسجلات (Logs) |
| 🟠 يتنزّل من جديد | آمن، بس ياخذ وقت أول مرة تحتاجه | Xcode DerivedData، متصفحات Playwright، Homebrew، CocoaPods، Gradle، كاش Flutter/Dart، Docker build cache |
| 🔴 راجعه بنفسك | ممكن يكون مهم لك، والقرار لك | Xcode Archives، المحاكيات، Android SDK، الملفات الكبيرة، سلة المهملات |

وفيه بعد:
- **مخلّفات المشاريع القديمة**: مثل `node_modules` و`.next` و`Pods` و`.venv` و`.dart_tool` و`build`، في المشاريع اللي ما عدّلتها من فترة (المدة تحددها أنت).
- **الملفات الكبيرة** (أكبر من 500 MB) **وملفات التثبيت** (`dmg` و`pkg`). هذي تنتقل لسلة المهملات، وتقدر ترجعها.
- **فلاتر** حسب القسم أو الأمان أو الحجم، وترتيب، وبحث.
- **نافذة تأكيد** قبل أي حذف، فيها القائمة والحجم.
- **تنظيف تلقائي كل أسبوع** (اختياري): ينظف الكاش الآمن بس، ويطلع لك إشعار بالنتيجة.

### 📊 الاستهلاك
- يعرض استهلاك الجهاز كامل: المعالج، والرام (مع حالة الضغط عليه)، والذاكرة المضغوطة، والـ Swap.
- يوريك كل برنامج وكم ياخذ من المعالج والرام. عمليات التطبيق الواحد تتجمّع في سطر واحد، مثلاً كل عمليات Chrome تطلع كسطر.
- فلاتر: الكل / التطبيقات / أدوات المطورين / خلفية / النظام. وترتيب حسب الرام أو المعالج أو الاسم.
- تقفل التطبيق بالطريقة العادية (ويسألك تحفظ شغلك)، أو تجبره على القفل لو كان معلّق.

### 🌐 البورتات المفتوحة
- يعرض كل برنامج فاتح بورت: **رقم البورت، واسم التطبيق، واللغة والإطار** (Next.js و Vite و NestJS و Expo و FastAPI و Django و Rails و PostgreSQL و Redis…)، ومن أي مجلد مشروع شغّال.
- ينبّهك على البرامج **المفتوحة للشبكة**، يعني اللي يقدر يوصل لها أي جهاز على نفس الواي فاي.
- **تقدر تقفل برنامج واحد، أو المحدد، أو الكل.** وكل نوع ينقفل بالطريقة الصحيحة:
  - العمليات العادية: أمر إغلاق، ثم إغلاق بالقوة لو ما استجابت.
  - خدمات Homebrew: `brew services stop`.
  - حاويات Docker: `docker stop`، وبياناتها ما تنحذف.
- فلاتر: سيرفرات تطوير / قواعد بيانات / Docker / تطبيقات / النظام.

### ✨ أيقونة شريط القوائم
نظيف يشتغل في الخلفية، وله أيقونة صغيرة ✨ فوق في شريط القوائم. لما تقفل النافذة يختفي من الـ Dock ويظل شغّال.
لما تضغط الأيقونة تنفتح لك لوحة صغيرة فيها:
- **المعالج والرام والمساحة الفاضية**، والأرقام تتحدث كل 3 ثواني من النظام مباشرة.
- **أكثر 5 برامج استهلاكاً** للرام أو المعالج.
- **سيرفرات التطوير وقواعد البيانات الشغالة** مع البورت، وزر يفتحها في المتصفح.
- قفل أي برنامج أو سيرفر بضغطتين (الأولى تطلع لك «متأكد؟»)، وزر «اقفل الكل» للسيرفرات.
- **اختصارات** تفتح التنظيف أو الاستهلاك أو البورتات.
- **خيارات:** «يشتغل مع تشغيل الجهاز»، و«ابدأ في الخلفية بدون نافذة»، وإيش يطلع جنب الأيقونة (الأيقونة بس، أو معها نسبة الرام، أو نسبة المعالج).

---

## 🐧 نسخة السيرفرات (Linux)

في مجلد [`linux/`](linux/) نسخة سطر أوامر للسيرفرات. تسجّل تاريخ الاستهلاك، وكل مرة ينضغط فيها السيرفر تسجّل **مين السبب وليش**، وتنظّف Docker والكاش، وتعرض البورتات. وتشتغل مع Grafana. التفاصيل في [linux/README.md](linux/README.md).

---

## الأمان

- **ما يحتاج `sudo`**، ولا يلمس ملفات النظام.
- **يفضّل أمر التنظيف حق كل أداة** إذا كان موجود، مثل `npm cache clean` و`uv cache clean` و`brew cleanup`.
- **الحذف من مجلدات محددة بس:** مجلدات الكاش المعروفة، ومجلدات البناء المعروفة داخل مجلدات مشاريعك.
- **ما يلمس أبداً:** بيانات Docker (volumes)، والحاويات، والصور اللي لها اسم، وملفاتك الشخصية، وبيانات التطبيقات.
- **الملفات الكبيرة ما تنحذف**، تنتقل لسلة المهملات وتقدر ترجعها.
- **العناصر الحساسة** (Archives والمحاكيات وAndroid SDK) ما تنحذف من التطبيق أبداً. التطبيق يفتحها لك في Finder وأنت تقرر.

---

## التثبيت

### من صفحة Releases
1. نزّل `Nadeef.zip` من [Releases](../../releases) وفك الضغط.
2. انقل `Nadeef.app` لمجلد **Applications**.
3. لو macOS قال إن التطبيق من مطوّر غير معروف: اضغط عليه **كليك يمين ← Open** أول مرة. أو شغّل هالأمر:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Nadeef.app
   ```

### من الكود
تحتاج macOS 14 أو أحدث، و Xcode أو Command Line Tools (Swift 5.9+).

```bash
git clone <repo-url> nadeef && cd nadeef
./build-app.sh --install
```

| الأمر | إيش يسوي |
|---|---|
| `./build-app.sh` | يبني `Nadeef.app` جنب السكربت |
| `./build-app.sh --install` | يبنيه وينسخه لـ `/Applications` |
| `./build-app.sh --zip` | يبنيه ويسوي `Nadeef.zip` عشان تنشره في Releases |
| `swift assets/make-icon.swift` | يرسم الأيقونة من جديد |

> **التوقيع:** السكربت يستخدم أول شهادة Apple Development أو Developer ID يلقاها في جهازك، وتقدر تحدد غيرها بـ `SIGN_IDENTITY="..."`. بالشهادة يتذكر macOS الصلاحيات حتى بعد ما تعيد بناء التطبيق. بدون شهادة يتوقّع التوقيع المحلي (ad-hoc)، ويرجع macOS يسأل عن الصلاحيات بعد كل بناء.

---

## الصلاحيات

macOS يسأل عن كل مجلد محمي لحاله (التنزيلات، المستندات، سطح المكتب…). عشان ما يسألك كل شوي:

**الإعدادات ← الخصوصية والأمان ← الوصول الكامل للقرص ← فعّل Nadeef**

التطبيق يعرض لك شريط فيه زر يفتح هالإعدادات مباشرة. وبشكل افتراضي **ما يدوّر في سطح المكتب والمستندات** إلا إذا فعّلت هالخيار من الإعدادات.

---

## سكربت سطر الأوامر

نفس منطق التنظيف موجود في [`cleanup-caches.sh`](cleanup-caches.sh) لو تبي تستخدمه من الطرفية أو تجدوله:

```bash
./cleanup-caches.sh              # تقرير بس، ما يحذف شي
./cleanup-caches.sh --clean      # ينظف الكاش الآمن (يسألك مرة قبل)
./cleanup-caches.sh --projects   # يحذف مخلّفات المشاريع القديمة (يسألك مرة قبل)
./cleanup-caches.sh --dry-run    # يوريك إيش بيحذف بدون ما يحذف
```

التقارير تنحفظ في `~/cleanup-reports`.

---

## هيكل المشروع

```
Sources/Nadeef/
  App.swift            التطبيق والتابات وشريط الصلاحيات
  Catalog.swift        كل عناصر التنظيف مع شرحها، وسكربتات فحص المشاريع والملفات الكبيرة
  Store.swift          الفحص والتنظيف وقواعد الأمان
  Views.swift          واجهة تابة التنظيف والإعدادات
  Ports.swift          قراءة البورتات (lsof) وكشف اللغة، و Docker و Homebrew
  PortsView.swift      واجهة البورتات
  Processes.swift      قراءة الاستهلاك (top/ps) وتجميع العمليات حسب التطبيق
  ProcessesView.swift  واجهة الاستهلاك
  MenuBar.swift        أيقونة شريط القوائم ولوحتها، وقراءة المعالج والرام، والتشغيل مع الجهاز
  Schedule.swift       التنظيف التلقائي الأسبوعي (LaunchAgent)
  Shell.swift          تشغيل الأوامر وأدوات مساعدة
assets/                الأيقونة وسكربت رسمها
build-app.sh           يبني التطبيق ويوقّعه
cleanup-caches.sh      نسخة سطر الأوامر
```

---

## English summary

**Nadeef** ("clean" in Arabic) is a native macOS app with an Arabic interface. It has three tabs:

- **Clean**: safe cleanup of developer caches and old project build folders. Every item is colour-coded by risk and explains what it is and what happens if you delete it.
- **Usage**: live CPU and RAM per app, grouped like Activity Monitor, with filters and quit / force quit.
- **Menu bar**: runs in the background with a ✨ icon; a drop-down panel shows CPU, RAM, disk, top apps and running dev servers you can close.
- **Ports**: every listening TCP port, with the app, language, framework and project folder. You can close one, a selection, or all of them, the right way for each kind (process, Homebrew service, Docker container).

It needs no `sudo`, never touches system files, and shows a confirmation before any delete. Build it with `./build-app.sh --install` (macOS 14+, Swift 5.9+).
