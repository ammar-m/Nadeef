package main

import (
	"math"
	"sort"
	"time"
)

type prevProc struct{ start, ticks, rb, wb uint64 }

type Sampler struct {
	prevCPU cpuTimes
	prevT   time.Time
	prev    map[int]prevProc
	meta    map[int]procMeta
	dk      *Docker
	topN    int
}

func NewSampler() *Sampler {
	return &Sampler{prev: map[int]prevProc{}, meta: map[int]procMeta{}, dk: NewDocker(), topN: 10}
}

func round1(x float64) float64 { return math.Round(x*10) / 10 }

// Take reads the whole system once. CPU and disk rates are since the previous call.
func (s *Sampler) Take() Sample {
	now := time.Now()
	dt := now.Sub(s.prevT).Seconds()
	first := s.prevT.IsZero()
	ct, ncpu := readCPUTimes()
	smp := Sample{T: now.Unix(), NCPU: ncpu, Load: readLoad(), OOM: readOOMKills(), Disks: readDisks()}
	if !first && ct.total > s.prevCPU.total {
		d := float64(ct.total - s.prevCPU.total)
		idle := float64((ct.idle - s.prevCPU.idle) + (ct.iowait - s.prevCPU.iowait))
		smp.CPU = round1(100 * (d - idle) / d)
		smp.IOW = round1(100 * float64(ct.iowait-s.prevCPU.iowait) / d)
	}
	mi := readMeminfo()
	smp.MemT = mi["MemTotal"]
	if avail, ok := mi["MemAvailable"]; ok {
		smp.MemU = smp.MemT - avail
	} else {
		smp.MemU = smp.MemT - mi["MemFree"] - mi["Buffers"] - mi["Cached"]
	}
	smp.SwapT, smp.SwapU = mi["SwapTotal"], mi["SwapTotal"]-mi["SwapFree"]
	smp.PSI.CPU, _ = readPSI("cpu")
	smp.PSI.Mem, smp.PSI.MemFull = readPSI("memory")
	smp.PSI.IO, smp.PSI.IOFull = readPSI("io")

	groups := map[string]*Group{}
	next := make(map[int]prevProc, len(s.prev))
	for _, pid := range listPIDs() {
		p, ok := readProcStat(pid)
		if !ok || p.ppid == 2 || pid == 2 { // kernel threads
			continue
		}
		smp.Procs++
		p.rb, p.wb = readProcIO(pid)
		m, ok := s.meta[pid]
		if !ok || m.start != p.start {
			m = loadMeta(p)
			s.meta[pid] = m
		}
		var cpu, r, w float64
		if !first && dt > 0 {
			pp, had := s.prev[pid]
			if !had || pp.start != p.start { // started since the last reading
				pp = prevProc{start: p.start}
			}
			if p.ticks >= pp.ticks {
				cpu = float64(p.ticks-pp.ticks) / clkTck / dt * 100 / float64(ncpu)
			}
			if p.rb >= pp.rb {
				r = float64(p.rb-pp.rb) / dt
			}
			if p.wb >= pp.wb {
				w = float64(p.wb-pp.wb) / dt
			}
		}
		next[pid] = prevProc{start: p.start, ticks: p.ticks, rb: p.rb, wb: p.wb}

		g := groups[m.key]
		if g == nil {
			g = &Group{Key: m.key, Kind: m.kind}
			switch m.kind {
			case "c":
				g.Name = s.dk.Name(m.cid)
			case "s":
				g.Name = trimUnit(m.unit)
			default:
				g.Name = p.comm
			}
			groups[m.key] = g
		}
		g.CPU += cpu
		g.RSS += p.rss
		g.N++
		g.R += r
		g.W += w
		if p.rss >= g.maxRSS {
			g.maxRSS, g.Cmd, g.Dir, g.PID = p.rss, m.cmd, m.cwd, pid
		}
	}
	for pid := range s.meta {
		if _, ok := next[pid]; !ok {
			delete(s.meta, pid)
		}
	}
	s.prev, s.prevCPU, s.prevT = next, ct, now

	all := make([]*Group, 0, len(groups))
	for _, g := range groups {
		g.CPU, g.R, g.W = round1(g.CPU), math.Round(g.R), math.Round(g.W)
		all = append(all, g)
	}
	keep := map[string]bool{}
	pick := func(less func(a, b *Group) bool, n int, nonzero func(*Group) bool) {
		sort.Slice(all, func(i, j int) bool { return less(all[i], all[j]) })
		for i := 0; i < len(all) && i < n; i++ {
			if nonzero(all[i]) {
				keep[all[i].Key] = true
			}
		}
	}
	pick(func(a, b *Group) bool { return a.CPU > b.CPU }, s.topN, func(g *Group) bool { return g.CPU > 0 })
	pick(func(a, b *Group) bool { return a.R+a.W > b.R+b.W }, 5, func(g *Group) bool { return g.R+g.W > 0 })
	pick(func(a, b *Group) bool { return a.RSS > b.RSS }, s.topN, func(g *Group) bool { return true })
	for _, g := range all {
		if keep[g.Key] {
			smp.Groups = append(smp.Groups, *g)
		}
	}
	return smp
}

func trimUnit(u string) string {
	if len(u) > 8 && u[len(u)-8:] == ".service" {
		return u[:len(u)-8]
	}
	return u
}
