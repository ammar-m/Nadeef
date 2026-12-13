package main

import (
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"sort"
	"strings"
	"time"
)

// serveHTTP exposes Prometheus metrics for Grafana, plus JSON for the
// Grafana Infinity data source (history and incidents straight from nadeef).
func serveHTTP(cfg Config) {
	mux := http.NewServeMux()
	mux.HandleFunc("/metrics", func(w http.ResponseWriter, r *http.Request) {
		live.mu.Lock()
		s := live.sample
		incs := make([]Incident, 0, len(live.incidents))
		for _, i := range live.incidents {
			incs = append(incs, i)
		}
		live.mu.Unlock()
		w.Header().Set("Content-Type", "text/plain; version=0.0.4")
		p := func(name, labels string, v float64) {
			if labels != "" {
				labels = "{" + labels + "}"
			}
			fmt.Fprintf(w, "nadeef_%s%s %g\n", name, labels, v)
		}
		p("cpu_percent", "", s.CPU)
		p("iowait_percent", "", s.IOW)
		p("load1", "", s.Load)
		p("memory_used_bytes", "", float64(s.MemU))
		p("memory_total_bytes", "", float64(s.MemT))
		p("swap_used_bytes", "", float64(s.SwapU))
		p("pressure_avg10", `resource="cpu",type="some"`, s.PSI.CPU)
		p("pressure_avg10", `resource="memory",type="some"`, s.PSI.Mem)
		p("pressure_avg10", `resource="memory",type="full"`, s.PSI.MemFull)
		p("pressure_avg10", `resource="io",type="some"`, s.PSI.IO)
		p("pressure_avg10", `resource="io",type="full"`, s.PSI.IOFull)
		p("oom_kills_total", "", float64(s.OOM))
		for _, d := range s.Disks {
			p("disk_used_bytes", `mount="`+esc(d.Mount)+`"`, float64(d.Used))
			p("disk_avail_bytes", `mount="`+esc(d.Mount)+`"`, float64(d.Avail))
		}
		for _, g := range s.Groups {
			l := fmt.Sprintf(`group="%s",kind="%s"`, esc(g.Name), g.Kind)
			p("group_cpu_percent", l, g.CPU)
			p("group_memory_bytes", l, float64(g.RSS))
			p("group_processes", l, float64(g.N))
			p("group_disk_read_bytes_per_second", l, g.R)
			p("group_disk_write_bytes_per_second", l, g.W)
		}
		counts := map[string]int{}
		open := map[string]int{}
		for _, i := range incs {
			counts[i.Kind]++
			if i.End == 0 {
				open[i.Kind]++
			}
		}
		for _, k := range []string{"mem", "cpu", "io", "disk", "oom"} {
			p("incidents_total", `kind="`+k+`"`, float64(counts[k]))
			p("incident_open", `kind="`+k+`"`, float64(open[k]))
		}
	})
	mux.HandleFunc("/api/now", func(w http.ResponseWriter, r *http.Request) {
		live.mu.Lock()
		s := live.sample
		live.mu.Unlock()
		writeJSON(w, s)
	})
	mux.HandleFunc("/api/series", func(w http.ResponseWriter, r *http.Request) {
		from, to := rangeFromQuery(r)
		type row struct {
			Time   string  `json:"time"`
			CPU    float64 `json:"cpu"`
			Mem    float64 `json:"mem_percent"`
			Swap   uint64  `json:"swap_bytes"`
			PSIMem float64 `json:"pressure_mem"`
			PSIIO  float64 `json:"pressure_io"`
			PSICPU float64 `json:"pressure_cpu"`
			TopCPU string  `json:"top_cpu"`
			TopMem string  `json:"top_mem"`
		}
		var out []row
		for _, s := range LoadSamples(cfg.DataDir, from, to) {
			tc, tm := topNames(&s)
			out = append(out, row{time.Unix(s.T, 0).UTC().Format(time.RFC3339), s.CPU, round1(s.MemPct()), s.SwapU, s.PSI.Mem, s.PSI.IO, s.PSI.CPU, tc, tm})
		}
		writeJSON(w, out)
	})
	mux.HandleFunc("/api/incidents", func(w http.ResponseWriter, r *http.Request) {
		from, to := rangeFromQuery(r)
		type row struct {
			Incident
			Time    string `json:"time"`
			TimeEnd string `json:"timeEnd"`
			Text    string `json:"text"`
			Title   string `json:"title"`
		}
		var out []row
		for _, i := range LoadIncidents(cfg.DataDir) {
			end := i.End
			if end == 0 {
				end = time.Now().Unix()
			}
			if end < from.Unix() || i.Start > to.Unix() {
				continue
			}
			out = append(out, row{i, time.Unix(i.Start, 0).UTC().Format(time.RFC3339), time.Unix(end, 0).UTC().Format(time.RFC3339),
				strings.Join(i.Reasons, "\n"), i.Summary})
		}
		sort.Slice(out, func(a, b int) bool { return out[a].Start > out[b].Start })
		writeJSON(w, out)
	})
	log.Println("HTTP على", cfg.Listen, "(/metrics /api/series /api/incidents /api/now)")
	if err := http.ListenAndServe(cfg.Listen, mux); err != nil {
		log.Println("http:", err)
	}
}

func topNames(s *Sample) (cpu, mem string) {
	var bc, bm *Group
	for i := range s.Groups {
		g := &s.Groups[i]
		if bc == nil || g.CPU > bc.CPU {
			bc = g
		}
		if bm == nil || g.RSS > bm.RSS {
			bm = g
		}
	}
	if bc != nil {
		cpu = groupLabel(bc)
	}
	if bm != nil {
		mem = groupLabel(bm)
	}
	return
}

func rangeFromQuery(r *http.Request) (time.Time, time.Time) {
	to := time.Now()
	from := to.Add(-24 * time.Hour)
	q := r.URL.Query()
	if v := q.Get("since"); v != "" {
		if d, err := parseSince(v); err == nil {
			from = to.Add(-d)
		}
	}
	// Grafana passes ${__from} / ${__to} in milliseconds
	if v := q.Get("from"); v != "" {
		var ms int64
		fmt.Sscan(v, &ms)
		if ms > 0 {
			from = time.UnixMilli(ms)
		}
	}
	if v := q.Get("to"); v != "" {
		var ms int64
		fmt.Sscan(v, &ms)
		if ms > 0 {
			to = time.UnixMilli(ms)
		}
	}
	return from, to
}

func writeJSON(w http.ResponseWriter, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	json.NewEncoder(w).Encode(v)
}

func esc(s string) string {
	return strings.NewReplacer(`\`, `\\`, `"`, `\"`, "\n", " ").Replace(s)
}
