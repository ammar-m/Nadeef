package main

import (
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"syscall"
	"time"
)

const clkTck = 100.0

var pageSize = uint64(os.Getpagesize())

type PSI struct {
	CPU     float64 `json:"c"`
	Mem     float64 `json:"m"`
	MemFull float64 `json:"mf"`
	IO      float64 `json:"i"`
	IOFull  float64 `json:"if"`
}

type Disk struct {
	Mount string `json:"m"`
	Total uint64 `json:"t"`
	Used  uint64 `json:"u"`
	Avail uint64 `json:"a"`
}

func (d Disk) Pct() float64 {
	if d.Used+d.Avail == 0 {
		return 0
	}
	return 100 * float64(d.Used) / float64(d.Used+d.Avail)
}

// Group is one "thing" using resources: a container, a systemd service,
// or a program (by name and working folder). Processes of the same thing add up.
type Group struct {
	Key  string  `json:"k"`
	Kind string  `json:"kd"` // c = container, s = service, p = process
	Name string  `json:"n"`
	CPU  float64 `json:"c"`           // percent of the whole machine
	RSS  uint64  `json:"m"`           // bytes
	N    int     `json:"np"`          // number of processes
	R    float64 `json:"r,omitempty"` // disk read bytes/s
	W    float64 `json:"w,omitempty"` // disk write bytes/s
	Cmd  string  `json:"cmd,omitempty"`
	Dir  string  `json:"dir,omitempty"`
	PID  int     `json:"pid"`

	maxRSS uint64
}

type Sample struct {
	T      int64   `json:"t"`
	CPU    float64 `json:"cpu"`
	IOW    float64 `json:"iow"`
	NCPU   int     `json:"ncpu"`
	Load   float64 `json:"load"`
	MemT   uint64  `json:"mt"`
	MemU   uint64  `json:"mu"`
	SwapT  uint64  `json:"st"`
	SwapU  uint64  `json:"su"`
	PSI    PSI     `json:"psi"`
	Disks  []Disk  `json:"d"`
	OOM    uint64  `json:"oom"`
	Procs  int     `json:"np"`
	Groups []Group `json:"g"`

	persisted bool
}

func (s *Sample) MemPct() float64 {
	if s.MemT == 0 {
		return 0
	}
	return 100 * float64(s.MemU) / float64(s.MemT)
}

func (s *Sample) Time() time.Time { return time.Unix(s.T, 0) }

func (s *Sample) Group(key string) *Group {
	for i := range s.Groups {
		if s.Groups[i].Key == key {
			return &s.Groups[i]
		}
	}
	return nil
}

// ---------- system-wide readers ----------

type cpuTimes struct{ total, idle, iowait uint64 }

func readCPUTimes() (cpuTimes, int) {
	data, _ := os.ReadFile("/proc/stat")
	var ct cpuTimes
	n := 0
	for _, line := range strings.Split(string(data), "\n") {
		if strings.HasPrefix(line, "cpu ") {
			for i, v := range strings.Fields(line)[1:] {
				if i >= 8 { // guest time is already inside user time
					break
				}
				x, _ := strconv.ParseUint(v, 10, 64)
				ct.total += x
				switch i {
				case 3:
					ct.idle = x
				case 4:
					ct.iowait = x
				}
			}
		} else if strings.HasPrefix(line, "cpu") {
			n++
		}
	}
	if n == 0 {
		n = 1
	}
	return ct, n
}

func readMeminfo() map[string]uint64 {
	m := map[string]uint64{}
	data, _ := os.ReadFile("/proc/meminfo")
	for _, line := range strings.Split(string(data), "\n") {
		k, v, ok := strings.Cut(line, ":")
		if !ok {
			continue
		}
		f := strings.Fields(v)
		if len(f) == 0 {
			continue
		}
		x, _ := strconv.ParseUint(f[0], 10, 64)
		m[k] = x * 1024
	}
	return m
}

// readPSI returns the 10-second averages; -1 when the kernel has no PSI.
func readPSI(res string) (some, full float64) {
	some, full = -1, -1
	data, err := os.ReadFile("/proc/pressure/" + res)
	if err != nil {
		return
	}
	for _, line := range strings.Split(string(data), "\n") {
		f := strings.Fields(line)
		if len(f) < 2 || !strings.HasPrefix(f[1], "avg10=") {
			continue
		}
		v, _ := strconv.ParseFloat(strings.TrimPrefix(f[1], "avg10="), 64)
		if f[0] == "some" {
			some = v
		} else if f[0] == "full" {
			full = v
		}
	}
	return
}

func readLoad() float64 {
	data, _ := os.ReadFile("/proc/loadavg")
	f := strings.Fields(string(data))
	if len(f) == 0 {
		return 0
	}
	v, _ := strconv.ParseFloat(f[0], 64)
	return v
}

func readOOMKills() uint64 {
	data, _ := os.ReadFile("/proc/vmstat")
	for _, line := range strings.Split(string(data), "\n") {
		if strings.HasPrefix(line, "oom_kill ") {
			v, _ := strconv.ParseUint(strings.TrimPrefix(line, "oom_kill "), 10, 64)
			return v
		}
	}
	return 0
}

var diskFS = map[string]bool{"ext2": true, "ext3": true, "ext4": true, "xfs": true, "btrfs": true,
	"zfs": true, "f2fs": true, "jfs": true, "reiserfs": true, "bcachefs": true}

func readDisks() []Disk {
	data, _ := os.ReadFile("/proc/mounts")
	seen := map[string]bool{}
	var out []Disk
	for _, line := range strings.Split(string(data), "\n") {
		f := strings.Fields(line)
		if len(f) < 3 || !diskFS[f[2]] || seen[f[0]] {
			continue
		}
		mount := strings.ReplaceAll(f[1], `\040`, " ")
		if strings.HasPrefix(mount, "/snap/") || strings.HasPrefix(mount, "/var/lib/docker/") ||
			strings.HasPrefix(mount, "/run/") || strings.HasPrefix(mount, "/boot/efi") {
			continue
		}
		var st syscall.Statfs_t
		if syscall.Statfs(mount, &st) != nil || st.Blocks*uint64(st.Bsize) < 1<<30 {
			continue
		}
		seen[f[0]] = true
		bs := uint64(st.Bsize)
		out = append(out, Disk{Mount: mount, Total: st.Blocks * bs,
			Used: (st.Blocks - st.Bfree) * bs, Avail: st.Bavail * bs})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Mount < out[j].Mount })
	return out
}

// ---------- per-process readers ----------

type procStat struct {
	pid, ppid    int
	comm         string
	start, ticks uint64
	rss, rb, wb  uint64
}

func readProcStat(pid int) (procStat, bool) {
	data, err := os.ReadFile("/proc/" + strconv.Itoa(pid) + "/stat")
	if err != nil {
		return procStat{}, false
	}
	s := string(data)
	i, j := strings.IndexByte(s, '('), strings.LastIndexByte(s, ')')
	if i < 0 || j < i || j+2 > len(s) {
		return procStat{}, false
	}
	f := strings.Fields(s[j+2:])
	if len(f) < 22 {
		return procStat{}, false
	}
	u := func(k int) uint64 { x, _ := strconv.ParseUint(f[k-3], 10, 64); return x }
	p := procStat{pid: pid, comm: s[i+1 : j]}
	p.ppid = int(u(4))
	p.ticks = u(14) + u(15)
	p.start = u(22)
	p.rss = u(24) * pageSize
	return p, true
}

func readProcIO(pid int) (rb, wb uint64) {
	data, err := os.ReadFile("/proc/" + strconv.Itoa(pid) + "/io")
	if err != nil {
		return
	}
	for _, line := range strings.Split(string(data), "\n") {
		if v, ok := strings.CutPrefix(line, "read_bytes: "); ok {
			rb, _ = strconv.ParseUint(v, 10, 64)
		} else if v, ok := strings.CutPrefix(line, "write_bytes: "); ok {
			wb, _ = strconv.ParseUint(v, 10, 64)
		}
	}
	return
}

type procMeta struct {
	start     uint64
	cmd, cwd  string
	kind, key string
	cid, unit string
}

func readCmdline(pid int, comm string) string {
	data, _ := os.ReadFile("/proc/" + strconv.Itoa(pid) + "/cmdline")
	cmd := strings.TrimSpace(strings.ReplaceAll(string(data), "\x00", " "))
	if cmd == "" {
		return "[" + comm + "]"
	}
	return truncate(cmd, 200)
}

func readCwd(pid int) string {
	cwd, _ := os.Readlink("/proc/" + strconv.Itoa(pid) + "/cwd")
	return strings.TrimSuffix(cwd, " (deleted)")
}

func loadMeta(p procStat) procMeta {
	m := procMeta{start: p.start, cmd: readCmdline(p.pid, p.comm), cwd: readCwd(p.pid)}
	cg, _ := os.ReadFile("/proc/" + strconv.Itoa(p.pid) + "/cgroup")
	m.kind, m.key, m.cid, m.unit = classify(string(cg), p.comm, m.cwd)
	return m
}

var hex64 = regexp.MustCompile(`[0-9a-f]{64}`)

// classify puts a process into a container, a systemd service, or a plain program.
func classify(cgroup, comm, cwd string) (kind, key, cid, unit string) {
	if id := hex64.FindString(cgroup); id != "" {
		for _, w := range []string{"docker", "containerd", "crio", "kubepods", "libpod"} {
			if strings.Contains(cgroup, w) {
				return "c", "c:" + id[:12], id, ""
			}
		}
	}
	path := ""
	for _, line := range strings.Split(cgroup, "\n") {
		if strings.HasPrefix(line, "0::") || strings.Contains(line, "name=systemd:") {
			path = line[strings.LastIndex(line, ":")+1:]
			break
		}
	}
	if path != "" && !strings.Contains(path, "user.slice") {
		parts := strings.Split(path, "/")
		for i := len(parts) - 1; i >= 0; i-- {
			if strings.HasSuffix(parts[i], ".service") {
				if !launcherUnit(parts[i]) {
					return "s", "s:" + parts[i], "", parts[i]
				}
				break
			}
		}
	}
	key = "p:" + comm
	if cwd != "" && cwd != "/" {
		key += "@" + cwd
	}
	return "p", key, "", ""
}

// launcherUnit: services that only start other programs; split them by program instead.
func launcherUnit(u string) bool {
	for _, p := range []string{"cron", "crond", "pm2", "supervisor", "user@", "atd", "screen", "tmux", "forever"} {
		if strings.HasPrefix(u, p) {
			return true
		}
	}
	return false
}

func listPIDs() []int {
	ents, _ := os.ReadDir("/proc")
	pids := make([]int, 0, len(ents))
	for _, e := range ents {
		if pid, err := strconv.Atoi(e.Name()); err == nil {
			pids = append(pids, pid)
		}
	}
	return pids
}

func truncate(s string, n int) string {
	r := []rune(s)
	if len(r) <= n {
		return s
	}
	return string(r[:n-1]) + "…"
}

func shortDir(d string) string {
	if d == "" || d == "/" {
		return ""
	}
	parts := strings.Split(strings.Trim(d, "/"), "/")
	if len(parts) > 2 {
		return "…/" + filepath.Join(parts[len(parts)-2:]...)
	}
	return d
}
