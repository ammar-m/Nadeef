package main

import (
	"fmt"
	"os/exec"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"
)

// metric returns how much a group contributes to a kind of pressure.
func metric(kind string, g *Group) float64 {
	switch kind {
	case "cpu":
		return g.CPU
	case "io", "disk":
		return g.R + g.W
	default:
		return float64(g.RSS)
	}
}

func groupLabel(g *Group) string {
	switch g.Kind {
	case "c":
		return "حاوية " + g.Name
	case "s":
		return "خدمة " + g.Name
	}
	if d := shortDir(g.Dir); d != "" {
		return g.Name + " (" + d + ")"
	}
	return g.Name
}

func groupValue(kind string, g *Group, s *Sample) string {
	switch kind {
	case "cpu":
		cores := g.CPU * float64(s.NCPU) / 100
		return fmt.Sprintf("%.0f%% من المعالج (≈ %.1f نواة)", g.CPU, cores)
	case "io", "disk":
		return fmt.Sprintf("يقرأ %s ويكتب %s", fmtRate(g.R), fmtRate(g.W))
	}
	return fmt.Sprintf("%s (%.0f%% من الرام)", fmtBytes(g.RSS), pct(g.RSS, s.MemT))
}

func headline(kind, target string, s *Sample) string {
	switch kind {
	case "mem", "oom":
		h := fmt.Sprintf("الرام %.0f%% (%s من %s)", s.MemPct(), fmtBytes(s.MemU), fmtBytes(s.MemT))
		if s.SwapU > 256<<20 {
			h += "، والـ swap " + fmtBytes(s.SwapU)
		}
		return h
	case "cpu":
		return fmt.Sprintf("المعالج %.0f%% (load %.1f على %d أنوية)", s.CPU, s.Load, s.NCPU)
	case "io":
		return fmt.Sprintf("القرص مضغوط: البرامج واقفة تنتظره %.0f%% من الوقت", s.PSI.IOFull)
	case "disk":
		for _, d := range s.Disks {
			if d.Mount == target {
				return fmt.Sprintf("القرص %s امتلى %.0f%% (باقي %s)", d.Mount, d.Pct(), fmtBytes(d.Avail))
			}
		}
		return "القرص " + target + " قرّب يمتلي"
	}
	return kind
}

// beforeSample finds the sample closest to 5 minutes before now.
func beforeSample(now *Sample, hist []*Sample) *Sample {
	var best *Sample
	for _, h := range hist {
		if h.T > now.T-20 {
			break
		}
		if best == nil || abs64(h.T-(now.T-300)) < abs64(best.T-(now.T-300)) {
			best = h
		}
	}
	return best
}

// analyze explains a pressure of the given kind at sample `now`, using earlier samples.
func analyze(kind, target string, now *Sample, hist []*Sample) (summary string, reasons []string, top []Group) {
	before := beforeSample(now, hist)
	mins := 0
	if before != nil {
		mins = int((now.T - before.T + 30) / 60)
	}
	gs := make([]*Group, 0, len(now.Groups))
	var total float64
	for i := range now.Groups {
		g := &now.Groups[i]
		total += metric(kind, g)
		if m := metric(kind, g); m > 0 && ((kind != "io" && kind != "disk") || m >= 512<<10) {
			gs = append(gs, g)
		}
	}
	sort.Slice(gs, func(i, j int) bool { return metric(kind, gs[i]) > metric(kind, gs[j]) })
	for i := 0; i < len(gs) && i < 5; i++ {
		top = append(top, *gs[i])
	}

	head := headline(kind, target, now)
	short := ""
	for i, g := range gs {
		if i >= 3 {
			break
		}
		m := metric(kind, g)
		share := 0.0
		switch kind {
		case "cpu":
			share = m / maxf(now.CPU, 1)
		case "mem", "oom":
			share = m / maxf(float64(now.MemU), 1)
		default:
			share = m / maxf(total, 1)
		}
		if i > 0 && share < 0.08 {
			break
		}
		line := groupLabel(g) + ": " + groupValue(kind, g, now)
		var notes []string
		if before != nil {
			bg := before.Group(g.Key)
			if bg == nil || metric(kind, bg) == 0 {
				notes = append(notes, "قبل "+minsAr(mins)+" ما كان له استهلاك يذكر — بدأ فجأة")
			} else {
				bm := metric(kind, bg)
				switch kind {
				case "mem", "oom":
					if m-bm > 100<<20 && m >= bm*1.2 {
						notes = append(notes, fmt.Sprintf("زاد %s خلال %s (كان %s)", fmtBytes(uint64(m-bm)), minsAr(mins), fmtBytes(uint64(bm))))
					}
				case "cpu":
					if bm < 20 && m >= 40 {
						notes = append(notes, fmt.Sprintf("قفز من %.0f%% إلى %.0f%% خلال %s", bm, m, minsAr(mins)))
					}
				}
				if g.N >= bg.N*2 && g.N-bg.N >= 3 {
					notes = append(notes, fmt.Sprintf("عدد العمليات زاد من %d إلى %d (workers أو مهمة تتكرر؟)", bg.N, g.N))
				}
			}
			if (kind == "mem" || kind == "oom") && steadyGrowth(g.Key, now, hist) {
				notes = append(notes, "يزيد باستمرار وما ينزل — غالباً تسريب ذاكرة (memory leak)")
			}
		}
		if h := hint(kind, g); h != "" && i == 0 {
			notes = append(notes, h)
		}
		if share >= 0.5 && i == 0 {
			notes = append(notes, fmt.Sprintf("لحاله %.0f%% من الحمل", share*100))
		}
		if len(notes) > 0 {
			line += " — " + strings.Join(notes, "، ")
		}
		reasons = append(reasons, line)
		if g.Cmd != "" {
			detail := "   ↳ " + truncate(g.Cmd, 110)
			if g.Dir != "" && g.Dir != "/" {
				detail += "   📁 " + g.Dir
			}
			reasons = append(reasons, detail)
		}
		if i == 0 {
			short = groupLabel(g)
			if len(notes) > 0 {
				short += " (" + notes[0] + ")"
			}
		}
	}
	switch kind {
	case "cpu":
		if now.IOW >= 15 {
			reasons = append(reasons, fmt.Sprintf("جزء كبير (%.0f%%) انتظار للقرص مو حساب — المشكلة غالباً في القرص", now.IOW))
		}
		if len(gs) > 0 && gs[0].CPU < now.CPU*0.25 {
			reasons = append(reasons, "ما فيه برنامج واحد واضح — الحمل موزّع على برامج كثيرة")
		}
	case "mem", "oom":
		if now.SwapT > 0 && now.SwapU > now.SwapT/2 {
			reasons = append(reasons, "الـ swap مستخدم أكثر من النص — السيرفر يصير بطيء لأنه يحط الرام على القرص")
		}
	case "disk":
		if len(gs) == 0 {
			reasons = append(reasons, "ما فيه برنامج يكتب بقوة الحين — القرص امتلى بالتدريج (سجلات، صور Docker، نسخ احتياطية...)")
		}
		reasons = append(reasons, "شغّل: sudo nadeef clean — يوريك إيش ينفع ينحذف")
	}
	if len(reasons) == 0 && kind != "disk" {
		reasons = append(reasons, "ما لقيت برنامج واضح مسبب (ممكن من خارج السيرفر أو من النواة)")
	}
	summary = head
	if short != "" {
		summary += " — السبب: " + short
	}
	return
}

// steadyGrowth is true when the group's memory rose in most steps over the window.
func steadyGrowth(key string, now *Sample, hist []*Sample) bool {
	var pts []float64
	var lastT int64
	for _, h := range hist {
		if h.T < now.T-600 || h.T-lastT < 60 {
			continue
		}
		if g := h.Group(key); g != nil {
			pts = append(pts, float64(g.RSS))
			lastT = h.T
		}
	}
	if g := now.Group(key); g != nil {
		pts = append(pts, float64(g.RSS))
	}
	if len(pts) < 5 || pts[len(pts)-1] < pts[0]*1.2 {
		return false
	}
	up := 0
	for i := 1; i < len(pts); i++ {
		if pts[i] > pts[i-1] {
			up++
		}
	}
	return float64(up) >= 0.8*float64(len(pts)-1)
}

func hint(kind string, g *Group) string {
	n := strings.ToLower(g.Name + " " + g.Cmd)
	has := func(w ...string) bool {
		for _, x := range w {
			if strings.Contains(n, x) {
				return true
			}
		}
		return false
	}
	switch {
	case has("postgres", "mysqld", "mariadb", "mongod"):
		if kind == "cpu" || kind == "io" {
			return "قاعدة بيانات: غالباً استعلام ثقيل أو ناقصه index — شوف الاستعلامات البطيئة"
		}
	case has("redis"):
		if kind == "mem" || kind == "oom" {
			return "Redis: حط maxmemory و سياسة حذف"
		}
	case has("java"):
		if kind == "mem" || kind == "oom" {
			return "Java: حدّد -Xmx عشان ما ياكل الرام كلها"
		}
	case has("rsync", "tar ", "gzip", "pg_dump", "mysqldump", "backup", "restic", "borg"):
		return "يبان إنه نسخة احتياطية — لو تتكرر بوقت الذروة انقلها لوقت هادي"
	case has("apt", "dpkg", "unattended-upgr", "dnf", "yum"):
		return "تحديثات النظام شغّالة"
	case has("docker build", "buildkit", "npm run build", "next build", "webpack", "vite build", "tsc"):
		return "عملية build — تاخذ الموارد مؤقتاً"
	}
	return ""
}

// ---------- OOM ----------

var oomRe = regexp.MustCompile(`(Memory cgroup out of memory|Out of memory)[^:]*: Killed process (\d+) \(([^)]+)\).*?anon-rss:(\d+)kB`)

type oomVictim struct {
	pid      int
	name     string
	rss      uint64
	cgroupOO bool
}

func findOOMVictims(since time.Duration) []oomVictim {
	var out []byte
	if p, err := exec.LookPath("journalctl"); err == nil {
		out, _ = exec.Command(p, "-k", "--no-pager", "-o", "cat", "--since", fmt.Sprintf("-%ds", int(since.Seconds()))).Output()
	}
	if len(out) == 0 {
		out, _ = exec.Command("dmesg").Output()
	}
	var vs []oomVictim
	seen := map[int]bool{}
	for _, m := range oomRe.FindAllStringSubmatch(string(out), -1) {
		pid, _ := strconv.Atoi(m[2])
		if seen[pid] {
			continue
		}
		seen[pid] = true
		kb, _ := strconv.ParseUint(m[4], 10, 64)
		vs = append(vs, oomVictim{pid: pid, name: m[3], rss: kb * 1024, cgroupOO: strings.HasPrefix(m[1], "Memory cgroup")})
	}
	return vs
}

func oomReasons(victims []oomVictim, prev *Sample) (summary string, lines []string) {
	if len(victims) == 0 {
		return "النظام قتل برنامج لأن الرام خلصت (OOM)", []string{"ما قدرت أقرأ اسم البرنامج من سجل النواة (يحتاج root)"}
	}
	v := victims[len(victims)-1]
	who := v.name
	if prev != nil {
		for _, g := range prev.Groups {
			if g.PID == v.pid || (g.Kind == "p" && g.Name == v.name) {
				who = groupLabel(&g)
				break
			}
		}
	}
	if v.cgroupOO {
		summary = fmt.Sprintf("انقتل %s لأنه وصل حد الرام المسموح له (memory limit) — مو الجهاز كامل", who)
		lines = append(lines, summary, "الحل: ارفع الـ limit حق الحاوية/الخدمة، أو شوف ليش يحتاج رام أكثر")
	} else {
		summary = fmt.Sprintf("النظام قتل %s لأن رام الجهاز خلصت (OOM)", who)
		lines = append(lines, summary)
	}
	for _, x := range victims {
		lines = append(lines, fmt.Sprintf("   ↳ %s (PID %d) كان ماخذ %s", x.name, x.pid, fmtBytes(x.rss)))
	}
	return
}

// ---------- formatting ----------

func fmtBytes(b uint64) string {
	f := float64(b)
	switch {
	case f >= 1<<40:
		return fmt.Sprintf("%.1f TB", f/(1<<40))
	case f >= 1<<30:
		return fmt.Sprintf("%.1f GB", f/(1<<30))
	case f >= 1<<20:
		return fmt.Sprintf("%.0f MB", f/(1<<20))
	case f >= 1<<10:
		return fmt.Sprintf("%.0f KB", f/(1<<10))
	}
	return fmt.Sprintf("%d B", b)
}

func fmtRate(r float64) string { return fmtBytes(uint64(r)) + "/s" }

func fmtDur(sec int64) string {
	switch {
	case sec < 60:
		return fmt.Sprintf("%d ثانية", sec)
	case sec < 3600:
		return fmt.Sprintf("%d دقيقة", sec/60)
	case sec < 86400:
		if m := (sec % 3600) / 60; m > 0 {
			return fmt.Sprintf("%d ساعة و %d دقيقة", sec/3600, m)
		}
		return fmt.Sprintf("%d ساعة", sec/3600)
	}
	return fmt.Sprintf("%d يوم", sec/86400)
}

func pct(a, b uint64) float64 {
	if b == 0 {
		return 0
	}
	return 100 * float64(a) / float64(b)
}

func maxf(a, b float64) float64 {
	if a > b {
		return a
	}
	return b
}

func abs64(x int64) int64 {
	if x < 0 {
		return -x
	}
	return x
}

var kindNames = map[string]string{"mem": "الرام", "cpu": "المعالج", "io": "ضغط القرص", "disk": "امتلاء القرص", "oom": "قتل برنامج (OOM)"}

func kindName(k string) string {
	if n, ok := kindNames[k]; ok {
		return n
	}
	return k
}

func minsAr(n int) string {
	switch {
	case n <= 1:
		return "دقيقة"
	case n == 2:
		return "دقيقتين"
	case n <= 10:
		return fmt.Sprintf("%d دقايق", n)
	}
	return fmt.Sprintf("%d دقيقة", n)
}
