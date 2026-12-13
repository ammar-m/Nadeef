package main

import (
	"flag"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"
)

func bar(p float64, width int) string {
	if p < 0 {
		p = 0
	}
	if p > 100 {
		p = 100
	}
	n := int(p/100*float64(width) + 0.5)
	return strings.Repeat("█", n) + strings.Repeat("░", width-n)
}

var sparks = []rune("▁▂▃▄▅▆▇█")

func spark(p float64) string {
	i := int(p / 100 * float64(len(sparks)-1))
	if i < 0 {
		i = 0
	}
	if i >= len(sparks) {
		i = len(sparks) - 1
	}
	return string(sparks[i])
}

func mark(p, warn float64) string {
	switch {
	case p >= warn:
		return "🔴"
	case p >= warn*0.8:
		return "🟠"
	}
	return "🟢"
}

func printSystem(s *Sample, cfg Config) {
	fmt.Printf("%s المعالج  %s %5.1f%%   load %.2f · %d أنوية", mark(s.CPU, cfg.CPUPct), bar(s.CPU, 20), s.CPU, s.Load, s.NCPU)
	if s.IOW >= 5 {
		fmt.Printf(" · انتظار القرص %.0f%%", s.IOW)
	}
	fmt.Println()
	fmt.Printf("%s الرام    %s %5.1f%%   %s من %s", mark(s.MemPct(), cfg.MemPct), bar(s.MemPct(), 20), s.MemPct(), fmtBytes(s.MemU), fmtBytes(s.MemT))
	if s.SwapT > 0 {
		fmt.Printf(" · swap %s", fmtBytes(s.SwapU))
	}
	fmt.Println()
	if s.PSI.Mem >= 0 {
		fmt.Printf("   الضغط (PSI): معالج %.0f%% · رام %.0f%% · قرص %.0f%%  (نسبة الوقت اللي البرامج تنتظر فيه)\n", s.PSI.CPU, s.PSI.Mem, s.PSI.IO)
	}
	for _, d := range s.Disks {
		fmt.Printf("%s %-8s %s %5.1f%%   باقي %s من %s\n", mark(d.Pct(), cfg.DiskPct), d.Mount, bar(d.Pct(), 20), d.Pct(), fmtBytes(d.Avail), fmtBytes(d.Total))
	}
}

func printTop(s *Sample, kind string, n int) {
	gs := append([]Group(nil), s.Groups...)
	sort.Slice(gs, func(i, j int) bool { return metric(kind, &gs[i]) > metric(kind, &gs[j]) })
	if len(gs) == 0 || metric(kind, &gs[0]) < 0.5 {
		fmt.Println("   ولا شي يذكر 👌")
		return
	}
	for i := 0; i < len(gs) && i < n; i++ {
		g := &gs[i]
		if metric(kind, g) < 0.5 {
			break
		}
		cnt := ""
		if g.N > 1 {
			cnt = fmt.Sprintf(" ×%d", g.N)
		}
		fmt.Printf("   %-42s %s%s\n", truncate(groupLabel(g), 42), groupValue(kind, g, s), cnt)
	}
}

func agentState(cfg Config) string {
	if out, err := exec.Command("systemctl", "is-active", "nadeef").Output(); err == nil && strings.TrimSpace(string(out)) == "active" {
		return "🟢 المراقبة شغّالة"
	}
	p := filepath.Join(cfg.DataDir, "samples", time.Now().Format("2006-01-02")+".jsonl")
	if st, err := os.Stat(p); err == nil && time.Since(st.ModTime()) < 2*time.Minute {
		return "🟢 المراقبة شغّالة"
	}
	return "⚪ المراقبة مو شغّالة — ما فيه سجل. ثبّتها: sudo nadeef install"
}

func cmdStatus(cfg Config) error {
	sm := NewSampler()
	sm.Take()
	time.Sleep(time.Second)
	s := sm.Take()
	host, _ := os.Hostname()
	fmt.Printf("نظيف · %s · %s\n\n", host, time.Now().Format("2006-01-02 15:04:05"))
	printSystem(&s, cfg)
	fmt.Println("\nأكثر شي ياكل الرام:")
	printTop(&s, "mem", 5)
	fmt.Println("\nأكثر شي ياكل المعالج:")
	printTop(&s, "cpu", 5)
	if os.Geteuid() == 0 {
		fmt.Println("\nأكثر شي يستخدم القرص:")
		printTop(&s, "io", 3)
	}
	var open []Incident
	for _, i := range LoadIncidents(cfg.DataDir) {
		if i.End == 0 {
			open = append(open, i)
		}
	}
	if len(open) > 0 {
		fmt.Println("\n🔴 مشاكل مستمرة الحين:")
		for _, i := range open {
			fmt.Printf("   %s  %s\n", i.ID, i.Summary)
		}
	}
	fmt.Println("\n" + agentState(cfg))
	if os.Geteuid() != 0 {
		fmt.Println("(شغّله بـ sudo عشان تشوف كل البرامج ومجلداتها)")
	}
	return nil
}

// parseSince accepts 30m, 6h, 2d, 1w.
func parseSince(v string) (time.Duration, error) {
	v = strings.TrimSpace(strings.TrimPrefix(v, "-"))
	if v == "" {
		return 0, fmt.Errorf("مدة فاضية")
	}
	unit := v[len(v)-1]
	n, err := strconv.ParseFloat(v[:len(v)-1], 64)
	if err != nil {
		return 0, fmt.Errorf("مدة غير مفهومة: %s (مثال: 30m أو 6h أو 2d)", v)
	}
	switch unit {
	case 's':
		return time.Duration(n * float64(time.Second)), nil
	case 'm':
		return time.Duration(n * float64(time.Minute)), nil
	case 'h':
		return time.Duration(n * float64(time.Hour)), nil
	case 'd':
		return time.Duration(n * 24 * float64(time.Hour)), nil
	case 'w':
		return time.Duration(n * 7 * 24 * float64(time.Hour)), nil
	}
	return 0, fmt.Errorf("مدة غير مفهومة: %s (مثال: 30m أو 6h أو 2d)", v)
}

// parseAt accepts "03:12", "2026-12-10 14:30", "yesterday 14:00", or an age like "2h".
func parseAt(v string) (time.Time, error) {
	now := time.Now()
	v = strings.TrimSpace(v)
	if d, err := parseSince(v); err == nil {
		return now.Add(-d), nil
	}
	day := now
	for _, p := range []string{"yesterday ", "امس ", "أمس "} {
		if rest, ok := strings.CutPrefix(v, p); ok {
			day, v = now.AddDate(0, 0, -1), rest
		}
	}
	for _, layout := range []string{"2006-01-02 15:04:05", "2006-01-02 15:04", "2006-01-02T15:04", "01-02 15:04"} {
		if t, err := time.ParseInLocation(layout, v, time.Local); err == nil {
			if t.Year() == 0 {
				t = t.AddDate(now.Year(), 0, 0)
			}
			return t, nil
		}
	}
	for _, layout := range []string{"15:04:05", "15:04"} {
		if t, err := time.ParseInLocation(layout, v, time.Local); err == nil {
			t = time.Date(day.Year(), day.Month(), day.Day(), t.Hour(), t.Minute(), t.Second(), 0, time.Local)
			if t.After(now) {
				t = t.AddDate(0, 0, -1)
			}
			return t, nil
		}
	}
	return time.Time{}, fmt.Errorf("وقت غير مفهوم: %q (أمثلة: 03:12  أو  \"2026-12-10 14:30\"  أو  2h)", v)
}

func cmdHistory(cfg Config, args []string) error {
	fs := flag.NewFlagSet("history", flag.ExitOnError)
	since := fs.String("since", "24h", "المدة: 2h أو 24h أو 7d")
	parseArgs(fs, args)
	d, err := parseSince(*since)
	if err != nil {
		return err
	}
	to := time.Now()
	from := to.Add(-d)
	samples := LoadSamples(cfg.DataDir, from, to)
	if len(samples) == 0 {
		fmt.Println("ما فيه سجل للفترة هذي.", agentState(cfg))
		return nil
	}
	step := time.Hour
	switch {
	case d <= 3*time.Hour:
		step = 5 * time.Minute
	case d <= 12*time.Hour:
		step = 15 * time.Minute
	case d > 3*24*time.Hour:
		step = 6 * time.Hour
	}
	incs := LoadIncidents(cfg.DataDir)
	fmt.Printf("السجل من %s (كل سطر = %s)\n\n", from.Format("01-02 15:04"), fmtDur(int64(step.Seconds())))
	fmt.Printf("%-11s  %-17s  %-13s  %-6s  %s\n", "الوقت", "المعالج متوسط/أعلى", "الرام أعلى", "قرص", "أكثر شي استهلك وقت الذروة")
	i := 0
	for b := from.Truncate(step); b.Before(to); b = b.Add(step) {
		end := b.Add(step)
		var n int
		var sum, maxC, maxM, maxIO float64
		var atC, atM *Sample
		for ; i < len(samples) && samples[i].T < end.Unix(); i++ {
			s := &samples[i]
			if s.T < b.Unix() {
				continue
			}
			n++
			sum += s.CPU
			if atC == nil || s.CPU > maxC {
				maxC, atC = s.CPU, s
			}
			if atM == nil || s.MemPct() > maxM {
				maxM, atM = s.MemPct(), s
			}
			if s.PSI.IOFull > maxIO {
				maxIO = s.PSI.IOFull
			}
		}
		if n == 0 {
			continue
		}
		who := ""
		if maxC >= 50 || maxM >= 80 {
			tc, tm := topNames(atC)
			_, tm = topNames(atM)
			if maxC >= 50 {
				who = "معالج: " + truncate(tc, 22)
			}
			if maxM >= 80 {
				if who != "" {
					who += " · "
				}
				who += "رام: " + truncate(tm, 22)
			}
		}
		var hit []string
		for _, inc := range incs {
			e := inc.End
			if e == 0 {
				e = to.Unix()
			}
			if inc.Start < end.Unix() && e >= b.Unix() {
				hit = append(hit, inc.ID)
			}
		}
		flag := ""
		switch {
		case len(hit) == 1:
			flag = " ⚠️ " + hit[0]
		case len(hit) > 1:
			flag = fmt.Sprintf(" ⚠️ %d حوادث (nadeef incidents)", len(hit))
		}
		fmt.Printf("%-11s  %s %3.0f%%/%3.0f%%       %s %3.0f%%        %s %3.0f%%  %s%s\n",
			b.Format("01-02 15:04"), spark(sum/float64(n)), sum/float64(n), maxC, spark(maxM), maxM, spark(maxIO), maxIO, who, flag)
	}
	fmt.Println("\nللتفاصيل: nadeef why <الوقت>   أو   nadeef why <رقم الحادثة>")
	return nil
}

func cmdIncidents(cfg Config, args []string) error {
	fs := flag.NewFlagSet("incidents", flag.ExitOnError)
	since := fs.String("since", "7d", "المدة: 24h أو 7d أو 30d")
	parseArgs(fs, args)
	d, err := parseSince(*since)
	if err != nil {
		return err
	}
	from := time.Now().Add(-d).Unix()
	var list []Incident
	for _, i := range LoadIncidents(cfg.DataDir) {
		if i.Start >= from || i.End == 0 || i.End >= from {
			list = append(list, i)
		}
	}
	if len(list) == 0 {
		fmt.Printf("ما صار ضغط على السيرفر آخر %s 👌\n%s\n", *since, agentState(cfg))
		return nil
	}
	for k := len(list) - 1; k >= 0; k-- {
		i := list[k]
		dur := "🔴 مستمر"
		if i.End > 0 {
			dur = fmtDur(i.End - i.Start)
			if i.Kind == "oom" {
				dur = "لحظة"
			}
		}
		fmt.Printf("● %s  %-16s %-12s %s\n   %s\n", time.Unix(i.Start, 0).Format("01-02 15:04"), i.ID, dur, kindName(i.Kind), i.Summary)
	}
	fmt.Println("\nللتفاصيل: nadeef why <رقم الحادثة>")
	return nil
}

func printIncident(i Incident) {
	fmt.Printf("الحادثة %s · %s\n", i.ID, kindName(i.Kind))
	fmt.Printf("بدأت:   %s\n", time.Unix(i.Start, 0).Format("2006-01-02 15:04:05"))
	if i.End > 0 {
		fmt.Printf("انتهت:  %s  (استمرت %s)\n", time.Unix(i.End, 0).Format("2006-01-02 15:04:05"), fmtDur(i.End-i.Start))
	} else {
		fmt.Println("انتهت:  لسا مستمرة 🔴")
	}
	if i.Kind != "oom" {
		fmt.Printf("الذروة: %.0f%% الساعة %s\n", i.Peak, time.Unix(i.PeakAt, 0).Format("15:04:05"))
	}
	fmt.Println("\nالخلاصة:\n  " + i.Summary)
	fmt.Println("\nليش؟")
	for _, r := range i.Reasons {
		fmt.Println("  " + r)
	}
}

func cmdWhy(cfg Config, args []string) error {
	fs := flag.NewFlagSet("why", flag.ExitOnError)
	pos := parseArgs(fs, args)
	if len(pos) == 0 {
		incs := LoadIncidents(cfg.DataDir)
		if len(incs) == 0 {
			return fmt.Errorf("اكتب وقت: nadeef why 03:12")
		}
		printIncident(incs[len(incs)-1])
		return nil
	}
	arg := strings.Join(pos, " ")
	incs := LoadIncidents(cfg.DataDir)
	for k := len(incs) - 1; k >= 0; k-- {
		if strings.HasPrefix(incs[k].ID, arg) {
			printIncident(incs[k])
			return nil
		}
	}
	at, err := parseAt(arg)
	if err != nil {
		return err
	}
	now, hist, err := loadMoment(cfg.DataDir, at)
	if err != nil {
		return err
	}
	fmt.Printf("السيرفر الساعة %s\n\n", now.Time().Format("2006-01-02 15:04:05"))
	printSystem(now, cfg)
	for _, i := range incs {
		e := i.End
		if e == 0 {
			e = time.Now().Unix()
		}
		if i.Start <= now.T+60 && e >= now.T-60 {
			fmt.Printf("\n⚠️ كانت فيه حادثة: %s — %s\n", i.ID, i.Summary)
		}
	}
	for _, k := range momentKinds(now) {
		fmt.Printf("\n%s:\n", kindName(k))
		if !underPressure(k, now) {
			fmt.Println("  عادي، ما كان عليه ضغط. أكثر شي:")
			printTop(now, k, 3)
			continue
		}
		_, reasons, _ := analyze(k, "", now, hist)
		for _, r := range reasons {
			fmt.Println("  " + r)
		}
	}
	return nil
}

// loadMoment returns the sample nearest to `at` and the ~10 minutes before it.
func loadMoment(dir string, at time.Time) (*Sample, []*Sample, error) {
	samples := LoadSamples(dir, at.Add(-11*time.Minute), at.Add(2*time.Minute))
	var now *Sample
	hist := make([]*Sample, 0, len(samples))
	for k := range samples {
		s := &samples[k]
		if s.T <= at.Unix()+30 {
			now = s
			hist = append(hist, s)
		}
	}
	if now == nil {
		return nil, nil, fmt.Errorf("ما عندي سجل حول %s", at.Format("2006-01-02 15:04"))
	}
	return now, hist[:len(hist)-1], nil
}

// momentKinds orders the resources to explain, the most loaded first.
func momentKinds(s *Sample) []string {
	kinds := []string{"mem", "cpu"}
	if s.CPU > s.MemPct() {
		kinds = []string{"cpu", "mem"}
	}
	if s.PSI.IOFull >= 5 || s.IOW >= 10 {
		kinds = append([]string{"io"}, kinds...)
	}
	return kinds
}

func underPressure(kind string, s *Sample) bool {
	switch kind {
	case "cpu":
		return s.CPU >= 30
	case "mem":
		return s.MemPct() >= 60
	}
	return true
}
