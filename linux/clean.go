package main

import (
	"flag"
	"fmt"
	"io/fs"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"syscall"
	"time"
)

const (
	tierSafe     = 0 // comes back by itself, nothing lost
	tierRefetch  = 1 // safe, but downloads again the next time it is needed
	tierReview   = 2 // may matter to you: reported, never deleted by nadeef
	tierProjects = 3 // old project leftovers (only with --projects)
)

type cleanItem struct {
	name, why string
	tier      int
	size      uint64
	paths     []string // folders whose contents are removed, or files removed
	contents  bool     // remove what is inside the folders, keep the folders
	run       func() error
	hint      string
}

var tierTitles = map[int]string{
	tierSafe:     "🟢 آمن تماماً (يرجع لحاله)",
	tierRefetch:  "🟠 يتنزّل من جديد وقت الحاجة (مع --all)",
	tierProjects: "🟠 مخلّفات مشاريع قديمة ومو شغّالة (مع --projects)",
	tierReview:   "🔴 راجعه بنفسك (نظيف ما يحذفه أبداً)",
}

func cmdClean(cfg Config, args []string) error {
	fsf := flag.NewFlagSet("clean", flag.ExitOnError)
	yes := fsf.Bool("yes", false, "نظّف فعلاً (بدونها تقرير بس)")
	all := fsf.Bool("all", false, "نظّف اللي يتنزّل من جديد بعد")
	projects := fsf.Bool("projects", false, "دوّر على مخلّفات المشاريع القديمة")
	dry := fsf.Bool("dry-run", false, "وريني إيش بينحذف بدون حذف")
	days := fsf.Int("days", cfg.ProjectDays, "المشروع يعتبر قديم بعد كم يوم بدون تعديل")
	quiet := fsf.Bool("quiet", false, "اطبع النتيجة بس")
	parseArgs(fsf, args)
	if os.Geteuid() != 0 {
		fmt.Println("تنبيه: بدون sudo أشوف ملفاتك بس، مو كاش Docker والسجلات والمستخدمين الثانيين.")
	}

	items := collectClean(cfg, *projects, *days)
	if !*quiet {
		printCleanReport(items, *projects)
	}
	if !*yes && !*dry {
		fmt.Println("\nما انحذف شي. للتنظيف:  sudo nadeef clean --yes   (أو --dry-run عشان تشوف بالتفصيل)")
		return nil
	}
	var freed uint64
	var failed []string
	for _, it := range items {
		if it.tier == tierReview || (it.tier == tierRefetch && !*all) || (it.tier == tierProjects && !*projects) || it.size == 0 {
			continue
		}
		if *dry {
			fmt.Printf("بينحذف: %s (%s)\n", it.name, fmtBytes(it.size))
			for _, p := range it.paths {
				fmt.Println("   ", p)
			}
			continue
		}
		var err error
		if it.run != nil {
			err = it.run()
		}
		for _, p := range it.paths {
			if e := safeRemove(p, it.contents); e != nil && err == nil {
				err = e
			}
		}
		if err != nil {
			failed = append(failed, fmt.Sprintf("%s: %v", it.name, err))
			continue
		}
		freed += it.size
	}
	if *dry {
		return nil
	}
	fmt.Printf("\n✨ تم. وفّرنا تقريباً %s\n", fmtBytes(freed))
	for _, f := range failed {
		fmt.Println("⚠️", f)
	}
	return nil
}

func printCleanReport(items []cleanItem, projects bool) {
	totals := map[int]uint64{}
	for _, it := range items {
		totals[it.tier] += it.size
	}
	for _, t := range []int{tierSafe, tierRefetch, tierProjects, tierReview} {
		if totals[t] == 0 && t != tierSafe {
			continue
		}
		fmt.Printf("\n%s — %s\n", tierTitles[t], fmtBytes(totals[t]))
		sorted := []cleanItem{}
		for _, it := range items {
			if it.tier == t && (it.size >= 1<<20 || (it.size == 0 && it.tier == tierProjects)) {
				sorted = append(sorted, it)
			}
		}
		sort.Slice(sorted, func(i, j int) bool { return sorted[i].size > sorted[j].size })
		for _, it := range sorted {
			fmt.Printf("  %9s  %s\n", fmtBytes(it.size), it.name)
			if it.why != "" {
				fmt.Printf("             %s\n", it.why)
			}
			if it.hint != "" {
				fmt.Printf("             💡 %s\n", it.hint)
			}
		}
	}
	if !projects {
		fmt.Println("\n(أضف --projects عشان أدوّر على node_modules و .venv و target في المشاريع القديمة)")
	}
}

func collectClean(cfg Config, projects bool, days int) []cleanItem {
	var items []cleanItem
	items = append(items, journalItem(cfg)...)
	items = append(items, pkgCacheItems()...)
	items = append(items, logItems()...)
	items = append(items, dockerItems()...)
	items = append(items, userCacheItems()...)
	if projects {
		items = append(items, projectItems(cfg, days)...)
	}
	return items
}

// ---------- system ----------

var journalRe = regexp.MustCompile(`take up ([0-9.]+)([KMGT]?)`)

func journalItem(cfg Config) []cleanItem {
	jc, err := exec.LookPath("journalctl")
	if err != nil || os.Geteuid() != 0 {
		return nil
	}
	out, _ := exec.Command(jc, "--disk-usage").Output()
	m := journalRe.FindStringSubmatch(string(out))
	if m == nil {
		return nil
	}
	used := parseSize(m[1] + m[2])
	limit := parseSize(cfg.JournalMax)
	if used <= limit {
		return nil
	}
	return []cleanItem{{name: "سجلات النظام (journald)", tier: tierSafe, size: used - limit,
		why: fmt.Sprintf("حجمها %s، نخليها %s ونحذف الأقدم", fmtBytes(used), cfg.JournalMax),
		run: func() error { return exec.Command(jc, "--vacuum-size="+cfg.JournalMax).Run() }}}
}

func parseSize(s string) uint64 {
	s = strings.ToUpper(strings.TrimSpace(strings.TrimSuffix(strings.ToUpper(s), "B")))
	mult := 1.0
	if s != "" {
		switch s[len(s)-1] {
		case 'K':
			mult = 1 << 10
		case 'M':
			mult = 1 << 20
		case 'G':
			mult = 1 << 30
		case 'T':
			mult = 1 << 40
		}
		if mult > 1 {
			s = s[:len(s)-1]
		}
	}
	v, _ := strconv.ParseFloat(s, 64)
	return uint64(v * mult)
}

func pkgCacheItems() []cleanItem {
	var items []cleanItem
	if p, err := exec.LookPath("apt-get"); err == nil {
		debs, _ := filepath.Glob("/var/cache/apt/archives/*.deb")
		var sz uint64
		for _, d := range debs {
			sz += diskUsage(d)
		}
		items = append(items, cleanItem{name: "ملفات تثبيت apt القديمة", tier: tierSafe, size: sz,
			why: "نسخ .deb اللي تثبّتت خلاص", run: func() error { return exec.Command(p, "clean").Run() }})
	}
	for _, mgr := range []string{"dnf", "yum"} {
		if p, err := exec.LookPath(mgr); err == nil {
			items = append(items, cleanItem{name: "كاش " + mgr, tier: tierSafe, size: diskUsage("/var/cache/" + mgr),
				run: func() error { return exec.Command(p, "clean", "packages").Run() }})
			break
		}
	}
	return items
}

var rotatedRe = regexp.MustCompile(`(\.gz|\.xz|\.bz2|\.zst|\.old|\.[0-9]+|\.[0-9]+\.log|-[0-9]{8})$`)

func logItems() []cleanItem {
	var old []string
	var sz uint64
	cut := time.Now().AddDate(0, 0, -7)
	filepath.WalkDir("/var/log", func(p string, d fs.DirEntry, err error) error {
		if err != nil || d.IsDir() || !rotatedRe.MatchString(d.Name()) {
			return nil
		}
		if info, err := d.Info(); err == nil && info.ModTime().Before(cut) && info.Mode().IsRegular() {
			old = append(old, p)
			sz += diskUsage(p)
		}
		return nil
	})
	items := []cleanItem{{name: "سجلات قديمة مضغوطة في /var/log (أقدم من أسبوع)", tier: tierSafe, size: sz, paths: old,
		why: "نسخ قديمة دوّرها logrotate، السجل الحالي ما ينلمس"}}
	var dumps []string
	var dsz uint64
	for _, dir := range []string{"/var/lib/systemd/coredump", "/var/crash"} {
		if s := diskUsage(dir); s > 0 {
			dumps = append(dumps, dir)
			dsz += s
		}
	}
	items = append(items, cleanItem{name: "ملفات الانهيار (core dumps)", tier: tierSafe, size: dsz, paths: dumps, contents: true,
		why: "نسخة من ذاكرة برنامج انهار، تفيد بس لو تبي تحقق في الانهيار"})
	return items
}

// ---------- Docker ----------

type dockerDF struct {
	Images []struct {
		ID         string `json:"Id"`
		RepoTags   []string
		Size       int64
		SharedSize int64
		Containers int
	}
	Containers []struct {
		ID     string `json:"Id"`
		Names  []string
		State  string
		SizeRw int64
	}
	Volumes []struct {
		Name      string
		UsageData struct{ Size, RefCount int64 }
	}
	BuildCache []struct {
		Size       int64
		InUse      bool
		LastUsedAt *time.Time
	}
}

func dockerItems() []cleanItem {
	dk := NewDocker()
	if !dk.ok {
		return nil
	}
	var df dockerDF
	if err := dk.do("GET", "/system/df", &df); err != nil {
		return []cleanItem{{name: "Docker: " + err.Error(), tier: tierReview}}
	}
	var items []cleanItem
	var bc uint64
	cut := time.Now().Add(-72 * time.Hour)
	for _, b := range df.BuildCache {
		if !b.InUse && (b.LastUsedAt == nil || b.LastUsedAt.Before(cut)) {
			bc += uint64(b.Size)
		}
	}
	filters := url.QueryEscape(`{"until":["72h"]}`)
	items = append(items, cleanItem{name: "Docker build cache (ما استُخدم من 3 أيام)", tier: tierSafe, size: bc,
		why: "طبقات build قديمة. الـ build الجاي ممكن ياخذ وقت أطول شوي",
		run: func() error { return dk.do("POST", "/build/prune?all=1&filters="+filters, nil) }})

	var dangling, unused uint64
	var unusedN int
	for _, im := range df.Images {
		own := uint64(im.Size - im.SharedSize)
		if im.SharedSize < 0 {
			own = uint64(im.Size)
		}
		untagged := len(im.RepoTags) == 0 || (len(im.RepoTags) == 1 && im.RepoTags[0] == "<none>:<none>")
		if im.Containers == 0 && untagged {
			dangling += own
		} else if im.Containers == 0 {
			unused += own
			unusedN++
		}
	}
	items = append(items, cleanItem{name: "صور Docker بدون اسم (<none>)", tier: tierSafe, size: dangling,
		why: "نسخ قديمة تبقى بعد كل build أو pull",
		run: func() error {
			return dk.do("POST", "/images/prune?filters="+url.QueryEscape(`{"dangling":["true"]}`), nil)
		}})
	if unused > 0 {
		items = append(items, cleanItem{name: fmt.Sprintf("%d صورة Docker لها اسم بس ما فيه حاوية تستخدمها", unusedN), tier: tierReview, size: unused,
			hint: "لو متأكد: docker image prune -a"})
	}
	var stopped uint64
	var stoppedN int
	for _, c := range df.Containers {
		if c.State != "running" {
			stopped += uint64(c.SizeRw)
			stoppedN++
		}
	}
	if stoppedN > 0 {
		items = append(items, cleanItem{name: fmt.Sprintf("%d حاوية واقفة", stoppedN), tier: tierReview, size: stopped,
			hint: "شوفها: docker ps -a -f status=exited   واحذف اللي ما تبيه: docker rm <الاسم>"})
	}
	var vol uint64
	var volN int
	for _, v := range df.Volumes {
		if v.UsageData.RefCount == 0 && v.UsageData.Size > 0 {
			vol += uint64(v.UsageData.Size)
			volN++
		}
	}
	if volN > 0 {
		items = append(items, cleanItem{name: fmt.Sprintf("%d volume ما تستخدمه أي حاوية", volN), tier: tierReview, size: vol,
			why: "انتبه: ممكن فيها قاعدة بيانات. نظيف ما يلمسها أبداً", hint: "docker volume ls -f dangling=true"})
	}
	logs, _ := filepath.Glob("/var/lib/docker/containers/*/*-json.log")
	var lsz uint64
	for _, l := range logs {
		lsz += diskUsage(l)
	}
	if lsz > 200<<20 {
		items = append(items, cleanItem{name: "سجلات الحاويات (json-file)", tier: tierReview, size: lsz,
			why:  "تكبر بلا حد إذا ما حطيت حد لها",
			hint: `حط في /etc/docker/daemon.json: {"log-driver":"json-file","log-opts":{"max-size":"50m","max-file":"3"}} وأعد إنشاء الحاويات`})
	}
	return items
}

// ---------- per-user developer caches ----------

var userCaches = []struct {
	rel, name string
	tier      int
}{
	{".npm/_cacache", "كاش npm", tierSafe},
	{".cache/pip", "كاش pip", tierSafe},
	{".cache/uv", "كاش uv", tierSafe},
	{".cache/yarn", "كاش Yarn", tierSafe},
	{".yarn/berry/cache", "كاش Yarn Berry", tierSafe},
	{".cache/go-build", "كاش Go build", tierSafe},
	{".cache/composer", "كاش Composer", tierSafe},
	{".composer/cache", "كاش Composer", tierSafe},
	{".bun/install/cache", "كاش Bun", tierSafe},
	{".cache/node-gyp", "كاش node-gyp", tierSafe},
	{".cache/typescript", "كاش TypeScript", tierSafe},
	{".cache/ms-playwright", "متصفحات Playwright", tierRefetch},
	{".cache/puppeteer", "متصفحات Puppeteer", tierRefetch},
	{".local/share/pnpm/store", "مخزن pnpm", tierRefetch},
	{".cache/pnpm", "كاش pnpm", tierRefetch},
	{".gradle/caches", "كاش Gradle", tierRefetch},
	{".m2/repository", "مكتبات Maven", tierRefetch},
	{".cargo/registry/cache", "كاش Cargo", tierRefetch},
	{"go/pkg/mod/cache/download", "تنزيلات Go modules", tierRefetch},
}

func homes() []string {
	var hs []string
	if os.Geteuid() != 0 {
		h, _ := os.UserHomeDir()
		return []string{h}
	}
	hs = append(hs, "/root")
	ents, _ := os.ReadDir("/home")
	for _, e := range ents {
		if e.IsDir() {
			hs = append(hs, filepath.Join("/home", e.Name()))
		}
	}
	return hs
}

func userCacheItems() []cleanItem {
	var items []cleanItem
	for _, uc := range userCaches {
		var paths []string
		var sz uint64
		for _, h := range homes() {
			p := filepath.Join(h, uc.rel)
			if s := diskUsage(p); s > 1<<20 {
				paths = append(paths, p)
				sz += s
			}
		}
		if sz > 0 {
			who := ""
			if len(paths) > 1 {
				who = fmt.Sprintf(" (%d مستخدمين)", len(paths))
			}
			items = append(items, cleanItem{name: uc.name + who, tier: uc.tier, size: sz, paths: paths, contents: true})
		}
	}
	return items
}

// ---------- old projects ----------

type leftover struct {
	dir    string
	marker []string // the folder only counts when one of these sits next to it
}

var leftovers = map[string]leftover{
	"node_modules":  {marker: []string{"package.json"}},
	".next":         {marker: []string{"package.json"}},
	".nuxt":         {marker: []string{"package.json"}},
	".turbo":        {marker: []string{"package.json"}},
	".parcel-cache": {marker: []string{"package.json"}},
	".venv":         {marker: []string{"pyproject.toml", "requirements.txt", "setup.py", "Pipfile"}},
	"venv":          {marker: []string{"pyproject.toml", "requirements.txt", "setup.py", "Pipfile"}},
	"target":        {marker: []string{"Cargo.toml"}},
	".dart_tool":    {marker: []string{"pubspec.yaml"}},
}

func runningDirs() []string {
	var dirs []string
	for _, pid := range listPIDs() {
		if cwd := readCwd(pid); cwd != "" && cwd != "/" {
			dirs = append(dirs, cwd)
		}
		data, _ := os.ReadFile("/proc/" + strconv.Itoa(pid) + "/cmdline")
		for _, a := range strings.Split(string(data), "\x00") {
			if strings.HasPrefix(a, "/") && len(a) > 1 {
				dirs = append(dirs, a)
			}
		}
	}
	return dirs
}

func projectItems(cfg Config, days int) []cleanItem {
	cut := time.Now().AddDate(0, 0, -days)
	running := runningDirs()
	inUse := func(project string) bool {
		for _, d := range running {
			if d == project || strings.HasPrefix(d, project+"/") {
				return true
			}
		}
		return false
	}
	var items []cleanItem
	skipped := 0
	for _, root := range cfg.ProjectRoots {
		rootDepth := strings.Count(filepath.Clean(root), "/")
		filepath.WalkDir(root, func(p string, d fs.DirEntry, err error) error {
			if err != nil || !d.IsDir() {
				return nil
			}
			if strings.Count(p, "/")-rootDepth > 6 {
				return filepath.SkipDir
			}
			name := d.Name()
			if name == ".git" || name == ".cache" || name == "proc" || strings.HasPrefix(p, "/var/lib/docker") {
				return filepath.SkipDir
			}
			lo, ok := leftovers[name]
			if !ok {
				return nil
			}
			project := filepath.Dir(p)
			hasMarker := false
			for _, m := range lo.marker {
				if _, err := os.Stat(filepath.Join(project, m)); err == nil {
					hasMarker = true
				}
			}
			if !hasMarker {
				return filepath.SkipDir
			}
			if newestEdit(project).After(cut) {
				return filepath.SkipDir
			}
			if inUse(project) {
				skipped++
				return filepath.SkipDir
			}
			sz := diskUsage(p)
			if sz > 10<<20 {
				items = append(items, cleanItem{name: shortDir(project) + "/" + name, tier: tierProjects, size: sz, paths: []string{p},
					why: fmt.Sprintf("%s · آخر تعديل %s", project, newestEdit(project).Format("2006-01-02"))})
			}
			return filepath.SkipDir
		})
	}
	if skipped > 0 {
		items = append(items, cleanItem{name: fmt.Sprintf("(تركت %d مشروع قديم لأنه شغّال الحين)", skipped), tier: tierProjects})
	}
	return items
}

// newestEdit is the latest modification among a project's own top-level files.
func newestEdit(project string) time.Time {
	var t time.Time
	ents, _ := os.ReadDir(project)
	for _, e := range ents {
		if _, ok := leftovers[e.Name()]; ok || e.Name() == ".git" {
			continue
		}
		if info, err := e.Info(); err == nil && info.ModTime().After(t) {
			t = info.ModTime()
		}
	}
	return t
}

// ---------- helpers ----------

func diskUsage(p string) uint64 {
	var total uint64
	filepath.WalkDir(p, func(_ string, d fs.DirEntry, err error) error {
		if err != nil {
			return nil
		}
		if info, err := d.Info(); err == nil {
			if st, ok := info.Sys().(*syscall.Stat_t); ok {
				total += uint64(st.Blocks) * 512
			}
		}
		return nil
	})
	return total
}

var neverRemove = map[string]bool{"/": true, "/home": true, "/root": true, "/var": true, "/var/log": true, "/usr": true,
	"/etc": true, "/opt": true, "/srv": true, "/var/www": true, "/var/lib": true, "/tmp": true, "/boot": true}

// safeRemove deletes a path (or only what is inside it) after basic sanity checks.
func safeRemove(p string, contents bool) error {
	p = filepath.Clean(p)
	if !filepath.IsAbs(p) || neverRemove[p] || strings.Count(p, "/") < 2 {
		return fmt.Errorf("رفضت أحذف %s", p)
	}
	for _, h := range homes() {
		if p == h {
			return fmt.Errorf("رفضت أحذف %s", p)
		}
	}
	if !contents {
		return os.RemoveAll(p)
	}
	ents, err := os.ReadDir(p)
	if err != nil {
		return nil
	}
	for _, e := range ents {
		if err := os.RemoveAll(filepath.Join(p, e.Name())); err != nil {
			return err
		}
	}
	return nil
}
