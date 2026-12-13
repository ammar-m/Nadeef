package main

import (
	"crypto/subtle"
	_ "embed"
	"net/http"
	"os"
	"strconv"
	"time"
)

//go:embed web/index.html
var indexHTML []byte

type seriesRow struct {
	T      int64   `json:"t"`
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

// series shrinks samples to about `points` rows, keeping the highest value of
// each slice so short spikes stay visible.
func series(samples []Sample, points int) []seriesRow {
	if points < 10 {
		points = 10
	}
	step := (len(samples) + points - 1) / points
	if step < 1 {
		step = 1
	}
	out := make([]seriesRow, 0, len(samples)/step+1)
	for i := 0; i < len(samples); i += step {
		end := i + step
		if end > len(samples) {
			end = len(samples)
		}
		row := seriesRow{T: samples[i].T}
		var atC, atM *Sample
		for k := i; k < end; k++ {
			s := &samples[k]
			if atC == nil || s.CPU > atC.CPU {
				atC = s
			}
			if atM == nil || s.MemPct() > atM.MemPct() {
				atM = s
			}
			row.Swap = max(row.Swap, s.SwapU)
			row.PSIMem = max(row.PSIMem, s.PSI.Mem)
			row.PSIIO = max(row.PSIIO, s.PSI.IO)
			row.PSICPU = max(row.PSICPU, s.PSI.CPU)
		}
		row.CPU, row.Mem = atC.CPU, round1(atM.MemPct())
		row.TopCPU, _ = topNames(atC)
		_, row.TopMem = topNames(atM)
		row.Time = time.Unix(row.T, 0).UTC().Format(time.RFC3339)
		out = append(out, row)
	}
	return out
}

func addWeb(cfg Config, mux *http.ServeMux) {
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/" {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Header().Set("Content-Security-Policy", "default-src 'self'; style-src 'unsafe-inline'; script-src 'unsafe-inline'")
		w.Write(indexHTML)
	})
	mux.HandleFunc("/api/info", func(w http.ResponseWriter, r *http.Request) {
		host, _ := os.Hostname()
		writeJSON(w, map[string]any{"host": host, "version": version,
			"thresholds": map[string]float64{"cpu": cfg.CPUPct, "mem": cfg.MemPct, "disk": cfg.DiskPct}})
	})
	// /api/why?t=<unix seconds>: what was using the server at that moment, and why
	mux.HandleFunc("/api/why", func(w http.ResponseWriter, r *http.Request) {
		t, err := strconv.ParseInt(r.URL.Query().Get("t"), 10, 64)
		if err != nil {
			http.Error(w, "t مطلوب", http.StatusBadRequest)
			return
		}
		now, hist, err := loadMoment(cfg.DataDir, time.Unix(t, 0))
		if err != nil {
			writeJSON(w, map[string]string{"error": err.Error()})
			return
		}
		type part struct {
			Kind     string   `json:"kind"`
			Title    string   `json:"title"`
			Pressure bool     `json:"pressure"`
			Summary  string   `json:"summary"`
			Reasons  []string `json:"reasons"`
			Top      []Group  `json:"top"`
		}
		var parts []part
		for _, k := range momentKinds(now) {
			p := part{Kind: k, Title: kindName(k), Pressure: underPressure(k, now)}
			p.Summary, p.Reasons, p.Top = analyze(k, "", now, hist)
			if !p.Pressure {
				p.Summary, p.Reasons = headline(k, "", now), nil
			}
			parts = append(parts, p)
		}
		writeJSON(w, map[string]any{"sample": now, "parts": parts})
	})
}

func basicAuth(password string, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		u, p, ok := r.BasicAuth()
		if !ok || u != "nadeef" || subtle.ConstantTimeCompare([]byte(p), []byte(password)) != 1 {
			w.Header().Set("WWW-Authenticate", `Basic realm="nadeef"`)
			http.Error(w, "unauthorized", http.StatusUnauthorized)
			return
		}
		next.ServeHTTP(w, r)
	})
}
