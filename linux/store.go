package main

import (
	"bufio"
	"compress/gzip"
	"encoding/json"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"
)

// Store keeps one JSON-lines file of samples per day (older days are gzipped)
// and one file of incidents.
type Store struct {
	dir      string
	keepDays int
	mu       sync.Mutex
	day      string
	f        *os.File
}

func OpenStore(dir string, keepDays int) (*Store, error) {
	if err := os.MkdirAll(filepath.Join(dir, "samples"), 0o755); err != nil {
		return nil, err
	}
	return &Store{dir: dir, keepDays: keepDays}, nil
}

func (st *Store) Append(s *Sample) error {
	st.mu.Lock()
	defer st.mu.Unlock()
	day := s.Time().Format("2006-01-02")
	if day != st.day || st.f == nil {
		if st.f != nil {
			st.f.Close()
		}
		f, err := os.OpenFile(filepath.Join(st.dir, "samples", day+".jsonl"), os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o644)
		if err != nil {
			return err
		}
		st.f, st.day = f, day
		go st.maintain(day)
	}
	b, _ := json.Marshal(s)
	_, err := st.f.Write(append(b, '\n'))
	s.persisted = true
	return err
}

// maintain gzips finished days and removes days older than keepDays.
func (st *Store) maintain(today string) {
	dir := filepath.Join(st.dir, "samples")
	ents, _ := os.ReadDir(dir)
	cut := time.Now().AddDate(0, 0, -st.keepDays).Format("2006-01-02")
	for _, e := range ents {
		name := e.Name()
		day := strings.SplitN(name, ".", 2)[0]
		p := filepath.Join(dir, name)
		if day < cut {
			os.Remove(p)
			continue
		}
		if strings.HasSuffix(name, ".jsonl") && day < today {
			gzipFile(p)
		}
	}
}

func gzipFile(p string) {
	in, err := os.Open(p)
	if err != nil {
		return
	}
	defer in.Close()
	out, err := os.Create(p + ".gz.tmp")
	if err != nil {
		return
	}
	zw := gzip.NewWriter(out)
	_, err = io.Copy(zw, in)
	if err2 := zw.Close(); err == nil {
		err = err2
	}
	if err2 := out.Close(); err == nil {
		err = err2
	}
	if err != nil {
		os.Remove(p + ".gz.tmp")
		return
	}
	if os.Rename(p+".gz.tmp", p+".gz") == nil {
		os.Remove(p)
	}
}

func LoadSamples(dir string, from, to time.Time) []Sample {
	var out []Sample
	for d := from.Truncate(24 * time.Hour).Add(-24 * time.Hour); !d.After(to.Add(24 * time.Hour)); d = d.Add(24 * time.Hour) {
		day := d.Format("2006-01-02")
		base := filepath.Join(dir, "samples", day+".jsonl")
		for _, p := range []string{base + ".gz", base} {
			readLines(p, func(b []byte) {
				var s Sample
				if json.Unmarshal(b, &s) == nil && s.T >= from.Unix() && s.T <= to.Unix() {
					s.persisted = true
					out = append(out, s)
				}
			})
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].T < out[j].T })
	// drop duplicates (a day may exist both gzipped and plain for a moment)
	dedup := out[:0]
	for i, s := range out {
		if i == 0 || s.T != out[i-1].T {
			dedup = append(dedup, s)
		}
	}
	return dedup
}

func readLines(p string, fn func([]byte)) {
	f, err := os.Open(p)
	if err != nil {
		return
	}
	defer f.Close()
	var r io.Reader = f
	if strings.HasSuffix(p, ".gz") {
		zr, err := gzip.NewReader(f)
		if err != nil {
			return
		}
		defer zr.Close()
		r = zr
	}
	sc := bufio.NewScanner(r)
	sc.Buffer(make([]byte, 1<<20), 8<<20)
	for sc.Scan() {
		fn(sc.Bytes())
	}
}

// ---------- incidents ----------

type Incident struct {
	ID      string   `json:"id"`
	Host    string   `json:"host"`
	Kind    string   `json:"kind"` // mem cpu io disk oom
	Target  string   `json:"target,omitempty"`
	Start   int64    `json:"start"`
	End     int64    `json:"end"` // 0 = still going
	Peak    float64  `json:"peak"`
	PeakAt  int64    `json:"peak_at"`
	Summary string   `json:"summary"`
	Reasons []string `json:"reasons"`
	Top     []Group  `json:"top"`
}

func (st *Store) SaveIncident(inc *Incident) error {
	st.mu.Lock()
	defer st.mu.Unlock()
	f, err := os.OpenFile(filepath.Join(st.dir, "incidents.jsonl"), os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o644)
	if err != nil {
		return err
	}
	defer f.Close()
	b, _ := json.Marshal(inc)
	_, err = f.Write(append(b, '\n'))
	return err
}

// LoadIncidents returns the latest version of each incident, oldest first.
func LoadIncidents(dir string) []Incident {
	byID := map[string]Incident{}
	var order []string
	readLines(filepath.Join(dir, "incidents.jsonl"), func(b []byte) {
		var inc Incident
		if json.Unmarshal(b, &inc) != nil {
			return
		}
		if _, ok := byID[inc.ID]; !ok {
			order = append(order, inc.ID)
		}
		byID[inc.ID] = inc
	})
	out := make([]Incident, 0, len(order))
	for _, id := range order {
		out = append(out, byID[id])
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].Start < out[j].Start })
	return out
}
