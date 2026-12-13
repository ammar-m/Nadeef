package main

import (
	"strings"
	"testing"
	"time"
)

const gb = 1 << 30

func mk(t int64, memU uint64, cpu float64, gs ...Group) *Sample {
	return &Sample{T: t, MemT: 8 * gb, MemU: memU, CPU: cpu, NCPU: 4, Groups: gs}
}

func TestMemoryLeakAndGrowth(t *testing.T) {
	var hist []*Sample
	base := int64(1_000_000)
	for i := 0; i <= 10; i++ { // api grows every minute for 10 minutes
		api := Group{Key: "c:abc", Kind: "c", Name: "api", RSS: uint64(1*gb + i*400<<20), N: 1, Cmd: "node server.js", Dir: "/app"}
		db := Group{Key: "s:postgresql", Kind: "s", Name: "postgresql", RSS: 1 * gb, N: 8}
		hist = append(hist, mk(base+int64(i)*60, api.RSS+db.RSS+gb, 20, api, db))
	}
	now := hist[len(hist)-1]
	summary, reasons, top := analyze("mem", "", now, hist[:len(hist)-1])
	all := summary + "\n" + strings.Join(reasons, "\n")
	for _, want := range []string{"حاوية api", "زاد", "تسريب ذاكرة"} {
		if !strings.Contains(all, want) {
			t.Errorf("missing %q in:\n%s", want, all)
		}
	}
	if top[0].Name != "api" {
		t.Errorf("top = %s, want api", top[0].Name)
	}
}

func TestSuddenCPUAndNewProcess(t *testing.T) {
	before := mk(1000, 2*gb, 10, Group{Key: "s:nginx", Kind: "s", Name: "nginx", CPU: 5, N: 2})
	now := mk(1300, 2*gb, 95,
		Group{Key: "p:pg_dump@/root", Kind: "p", Name: "pg_dump", CPU: 70, N: 1, Cmd: "pg_dump mydb"},
		Group{Key: "s:nginx", Kind: "s", Name: "nginx", CPU: 20, N: 2})
	summary, reasons, _ := analyze("cpu", "", now, []*Sample{before})
	all := summary + "\n" + strings.Join(reasons, "\n")
	for _, want := range []string{"pg_dump", "بدأ فجأة", "نسخة احتياطية", "لحاله 74%"} {
		if !strings.Contains(all, want) {
			t.Errorf("missing %q in:\n%s", want, all)
		}
	}
}

func TestWorkersMultiplied(t *testing.T) {
	before := mk(1000, 2*gb, 30, Group{Key: "s:php-fpm", Kind: "s", Name: "php-fpm", CPU: 20, N: 4, RSS: gb})
	now := mk(1300, 7*gb, 50, Group{Key: "s:php-fpm", Kind: "s", Name: "php-fpm", CPU: 40, N: 40, RSS: 6 * gb})
	_, reasons, _ := analyze("mem", "", now, []*Sample{before})
	if !strings.Contains(strings.Join(reasons, "\n"), "من 4 إلى 40") {
		t.Errorf("worker growth not reported:\n%s", strings.Join(reasons, "\n"))
	}
}

func TestOOMParse(t *testing.T) {
	log := `[123.4] Memory cgroup out of memory: Killed process 4242 (node) total-vm:1234kB, anon-rss:524288kB, file-rss:0kB
[130.0] Out of memory: Killed process 777 (java) total-vm:9kB, anon-rss:2097152kB, file-rss:0kB`
	var vs []oomVictim
	for _, m := range oomRe.FindAllStringSubmatch(log, -1) {
		vs = append(vs, oomVictim{name: m[3], cgroupOO: strings.HasPrefix(m[1], "Memory cgroup")})
	}
	if len(vs) != 2 || vs[0].name != "node" || !vs[0].cgroupOO || vs[1].name != "java" || vs[1].cgroupOO {
		t.Fatalf("bad parse: %+v", vs)
	}
	sum, _ := oomReasons([]oomVictim{{pid: 1, name: "node", cgroupOO: true}}, nil)
	if !strings.Contains(sum, "memory limit") {
		t.Errorf("cgroup OOM not explained: %s", sum)
	}
}

func TestClassify(t *testing.T) {
	id := strings.Repeat("ab", 32)
	cases := []struct{ cg, kind, key string }{
		{"0::/system.slice/docker-" + id + ".scope", "c", "c:" + id[:12]},
		{"0::/system.slice/nginx.service", "s", "s:nginx.service"},
		{"0::/system.slice/pm2-root.service", "p", "p:node@/srv/app"},
		{"0::/user.slice/user-1000.slice/session-3.scope", "p", "p:node@/srv/app"},
		{"12:pids:/docker/" + id + "\n1:name=systemd:/docker/" + id, "c", "c:" + id[:12]},
	}
	for _, c := range cases {
		kind, key, _, _ := classify(c.cg, "node", "/srv/app")
		if kind != c.kind || key != c.key {
			t.Errorf("%s → %s %s, want %s %s", c.cg, kind, key, c.kind, c.key)
		}
	}
}

func TestHexAddr(t *testing.T) {
	if a, p := parseHexAddr("0100007F:0BB8"); a != "127.0.0.1" || p != 3000 {
		t.Errorf("got %s:%d", a, p)
	}
	if a, _ := parseHexAddr("00000000000000000000000001000000:0050"); a != "::1" {
		t.Errorf("got %s", a)
	}
}

func TestParseAt(t *testing.T) {
	at, err := parseAt("03:12")
	if err != nil || at.Hour() != 3 || at.Minute() != 12 || at.After(time.Now()) {
		t.Errorf("03:12 → %v %v", at, err)
	}
	if at, _ := parseAt("2h"); time.Since(at) < 119*time.Minute {
		t.Errorf("2h → %v", at)
	}
	if _, err := parseAt("2026-12-10 14:30"); err != nil {
		t.Error(err)
	}
}

func TestSafeRemoveRefuses(t *testing.T) {
	for _, p := range []string{"/", "/home", "/var/log", "relative/path", "/etc"} {
		if safeRemove(p, true) == nil {
			t.Errorf("safeRemove allowed %s", p)
		}
	}
}
