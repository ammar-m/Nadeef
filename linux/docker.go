package main

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"
)

type dockerPort struct {
	IP          string
	PrivatePort int
	PublicPort  int
	Type        string
}

type dockerCtr struct {
	ID     string `json:"Id"`
	Names  []string
	Image  string
	State  string
	Labels map[string]string
	Ports  []dockerPort
}

func (c dockerCtr) Name() string {
	if len(c.Names) > 0 {
		return strings.TrimPrefix(c.Names[0], "/")
	}
	return c.ID[:12]
}

type Docker struct {
	c       *http.Client
	mu      sync.Mutex
	ctrs    []dockerCtr
	fetched time.Time
	ok      bool
}

func NewDocker() *Docker {
	sock := "/var/run/docker.sock"
	if h := os.Getenv("DOCKER_HOST"); strings.HasPrefix(h, "unix://") {
		sock = strings.TrimPrefix(h, "unix://")
	}
	d := &Docker{}
	if _, err := os.Stat(sock); err != nil {
		return d
	}
	d.ok = true
	d.c = &http.Client{Timeout: 10 * time.Second, Transport: &http.Transport{
		DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
			return (&net.Dialer{}).DialContext(ctx, "unix", sock)
		}}}
	return d
}

func (d *Docker) do(method, path string, out any) error {
	if !d.ok {
		return fmt.Errorf("Docker مو موجود")
	}
	req, _ := http.NewRequest(method, "http://docker"+path, nil)
	resp, err := d.c.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(resp.Body)
	if resp.StatusCode >= 300 {
		return fmt.Errorf("docker %s: %s", resp.Status, strings.TrimSpace(string(body)))
	}
	if out != nil {
		return json.Unmarshal(body, out)
	}
	return nil
}

// Containers returns running containers, cached for a few seconds.
func (d *Docker) Containers(maxAge time.Duration) []dockerCtr {
	if !d.ok {
		return nil
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	if time.Since(d.fetched) > maxAge {
		var cs []dockerCtr
		if err := d.do("GET", "/containers/json", &cs); err == nil {
			d.ctrs = cs
		}
		d.fetched = time.Now()
	}
	return d.ctrs
}

func (d *Docker) Name(cid string) string {
	for _, age := range []time.Duration{60 * time.Second, 5 * time.Second} {
		for _, c := range d.Containers(age) {
			if strings.HasPrefix(c.ID, cid) {
				return c.Name()
			}
		}
	}
	return cid[:12]
}
