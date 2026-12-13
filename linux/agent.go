package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"net/url"
	"os"
	"os/signal"
	"strings"
	"sync"
	"syscall"
	"time"
)

type ruleState struct {
	on, off      int
	inc          *Incident
	analyzedPeak float64
}

type Detector struct {
	cfg     Config
	st      *Store
	host    string
	states  map[string]*ruleState
	lastOOM uint64
	started bool
}

type cond struct {
	key, kind, target string
	active            bool
	value             float64
	need              time.Duration
}

func (d *Detector) conditions(s *Sample) []cond {
	cs := []cond{
		{key: "mem", kind: "mem", active: s.MemPct() >= d.cfg.MemPct || s.PSI.MemFull >= 10, value: s.MemPct(), need: d.cfg.MemFor},
		{key: "cpu", kind: "cpu", active: s.CPU >= d.cfg.CPUPct, value: s.CPU, need: d.cfg.CPUFor},
		{key: "io", kind: "io", active: s.PSI.IOFull >= d.cfg.IOPct, value: s.PSI.IOFull, need: d.cfg.IOFor},
	}
	for _, dk := range s.Disks {
		cs = append(cs, cond{key: "disk:" + dk.Mount, kind: "disk", target: dk.Mount, active: dk.Pct() >= d.cfg.DiskPct, value: dk.Pct()})
	}
	return cs
}

// Step checks one sample; it returns true when a new incident was opened.
func (d *Detector) Step(s *Sample, ring []*Sample) (opened bool) {
	iv := int64(d.cfg.Interval / time.Second)
	for _, c := range d.conditions(s) {
		rs := d.states[c.key]
		if rs == nil {
			rs = &ruleState{}
			d.states[c.key] = rs
		}
		if c.active {
			rs.on, rs.off = rs.on+1, 0
		} else {
			rs.on, rs.off = 0, rs.off+1
		}
		if rs.inc == nil {
			if c.active && time.Duration(rs.on)*d.cfg.Interval >= c.need {
				inc := &Incident{Host: d.host, Kind: c.kind, Target: c.target,
					Start: s.T - int64(rs.on-1)*iv, Peak: round1(c.value), PeakAt: s.T}
				inc.ID = time.Unix(inc.Start, 0).Format("0102-150405") + "-" + c.kind
				inc.Summary, inc.Reasons, inc.Top = analyze(c.kind, c.target, s, ring)
				rs.inc, rs.analyzedPeak = inc, c.value
				d.save(inc)
				notify(d.cfg, fmt.Sprintf("⚠️ [%s] %s\n%s", d.host, inc.Summary, strings.Join(inc.Reasons, "\n")))
				opened = true
			}
			continue
		}
		inc := rs.inc
		if c.value > inc.Peak {
			inc.Peak, inc.PeakAt = round1(c.value), s.T
			if c.value >= rs.analyzedPeak+3 { // explain the worst moment, not the first one
				inc.Summary, inc.Reasons, inc.Top = analyze(c.kind, c.target, s, ring)
				rs.analyzedPeak = c.value
			}
		}
		if !c.active && time.Duration(rs.off)*d.cfg.Interval >= d.cfg.CloseAfter {
			inc.End = s.T - int64(rs.off)*iv
			d.save(inc)
			notify(d.cfg, fmt.Sprintf("✅ [%s] انتهى: %s — استمر %s، الذروة %.0f%%", d.host, kindName(inc.Kind), fmtDur(inc.End-inc.Start), inc.Peak))
			rs.inc = nil
		}
	}

	if d.started && s.OOM > d.lastOOM {
		var prev *Sample
		if len(ring) >= 2 {
			prev = ring[len(ring)-2]
		}
		inc := &Incident{Host: d.host, Kind: "oom", Start: s.T, End: s.T, PeakAt: s.T, Peak: float64(s.OOM - d.lastOOM)}
		inc.ID = s.Time().Format("0102-150405") + "-oom"
		victims := findOOMVictims(d.cfg.Interval + time.Minute)
		var lines []string
		inc.Summary, lines = oomReasons(victims, prev)
		if prev != nil {
			_, more, top := analyze("mem", "", prev, ring)
			lines = append(lines, "قبلها بلحظة:")
			lines = append(lines, more...)
			inc.Top = top
		}
		inc.Reasons = lines
		d.save(inc)
		notify(d.cfg, fmt.Sprintf("💥 [%s] %s\n%s", d.host, inc.Summary, strings.Join(lines, "\n")))
		opened = true
	}
	d.lastOOM, d.started = s.OOM, true
	return
}

func (d *Detector) anyOpen() bool {
	for _, rs := range d.states {
		if rs.inc != nil {
			return true
		}
	}
	return false
}

func (d *Detector) closeAll(t int64, why string) {
	for _, rs := range d.states {
		if rs.inc != nil {
			rs.inc.End = t
			rs.inc.Reasons = append(rs.inc.Reasons, why)
			d.save(rs.inc)
			rs.inc = nil
		}
	}
}

func (d *Detector) save(inc *Incident) {
	if err := d.st.SaveIncident(inc); err != nil {
		log.Println("save incident:", err)
	}
	live.setIncident(*inc)
}

func runAgent(cfg Config) error {
	st, err := OpenStore(cfg.DataDir, cfg.KeepDays)
	if err != nil {
		return err
	}
	host, _ := os.Hostname()
	if os.Geteuid() != 0 {
		log.Println("تنبيه: بدون root ما أقدر أشوف مجلدات وقراءات القرص لبرامج المستخدمين الثانيين")
	}
	det := &Detector{cfg: cfg, st: st, host: host, states: map[string]*ruleState{}}
	for _, inc := range LoadIncidents(cfg.DataDir) {
		live.setIncident(inc)
	}
	smp := NewSampler()
	smp.Take()
	if cfg.Listen != "" {
		go serveHTTP(cfg)
	}
	log.Printf("nadeef %s: يراقب كل %s، السجل في %s", version, cfg.Interval, cfg.DataDir)

	ringMax := int(11 * time.Minute / cfg.Interval)
	var ring []*Sample
	sig := make(chan os.Signal, 1)
	signal.Notify(sig, syscall.SIGTERM, syscall.SIGINT)
	tick := time.NewTicker(cfg.Interval)
	defer tick.Stop()
	for n := 1; ; n++ {
		select {
		case <-sig:
			det.closeAll(time.Now().Unix(), "(توقفت المراقبة والحادثة لسا مستمرة)")
			return nil
		case <-tick.C:
		}
		s := smp.Take()
		ring = append(ring, &s)
		if len(ring) > ringMax {
			ring = ring[len(ring)-ringMax:]
		}
		opened := det.Step(&s, ring)
		switch {
		case opened: // keep full detail of the minutes that led to it
			for _, r := range ring {
				if !r.persisted && r.T >= s.T-180 {
					st.Append(r)
				}
			}
		case det.anyOpen() || n%cfg.PersistEvery == 0:
			st.Append(&s)
		}
		live.setSample(s)
	}
}

// ---------- notifications ----------

func notify(cfg Config, text string) {
	if cfg.Webhook == "" && (cfg.TelegramToken == "" || cfg.TelegramChat == "") {
		return
	}
	go func() {
		c := &http.Client{Timeout: 15 * time.Second}
		if cfg.Webhook != "" {
			body, _ := json.Marshal(map[string]string{"text": text, "content": truncate(text, 1900)})
			if resp, err := c.Post(cfg.Webhook, "application/json", bytes.NewReader(body)); err != nil {
				log.Println("webhook:", err)
			} else {
				resp.Body.Close()
			}
		}
		if cfg.TelegramToken != "" && cfg.TelegramChat != "" {
			u := "https://api.telegram.org/bot" + cfg.TelegramToken + "/sendMessage"
			if resp, err := c.PostForm(u, url.Values{"chat_id": {cfg.TelegramChat}, "text": {truncate(text, 4000)}}); err != nil {
				log.Println("telegram:", err)
			} else {
				resp.Body.Close()
			}
		}
	}()
}

// ---------- live state for the HTTP endpoints ----------

type liveState struct {
	mu        sync.Mutex
	sample    Sample
	incidents map[string]Incident
}

var live = &liveState{incidents: map[string]Incident{}}

func (l *liveState) setSample(s Sample) { l.mu.Lock(); l.sample = s; l.mu.Unlock() }
func (l *liveState) setIncident(i Incident) {
	l.mu.Lock()
	l.incidents[i.ID] = i
	l.mu.Unlock()
}
