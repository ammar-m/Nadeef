package main

import (
	"bufio"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

type Config struct {
	Path         string
	Interval     time.Duration
	PersistEvery int
	DataDir      string
	KeepDays     int

	MemPct, CPUPct, IOPct, DiskPct float64
	MemFor, CPUFor, IOFor          time.Duration
	CloseAfter                     time.Duration

	Webhook       string
	TelegramToken string
	TelegramChat  string
	Listen        string
	Web           bool
	WebPassword   string

	ProjectRoots []string
	ProjectDays  int
	JournalMax   string
}

func defaultConfig() Config {
	dataDir := "/var/lib/nadeef"
	if os.Geteuid() != 0 {
		home, _ := os.UserHomeDir()
		dataDir = filepath.Join(home, ".local", "share", "nadeef")
	}
	return Config{
		Path:         "/etc/nadeef.conf",
		Interval:     5 * time.Second,
		PersistEvery: 3,
		DataDir:      dataDir,
		KeepDays:     30,
		MemPct:       90,
		CPUPct:       90,
		IOPct:        20,
		DiskPct:      90,
		MemFor:       30 * time.Second,
		CPUFor:       60 * time.Second,
		IOFor:        30 * time.Second,
		CloseAfter:   60 * time.Second,
		ProjectRoots: []string{"/srv", "/var/www", "/opt", "/home", "/root"},
		ProjectDays:  30,
		JournalMax:   "500M",
		Web:          true,
	}
}

func LoadConfig() Config {
	c := defaultConfig()
	if p := os.Getenv("NADEEF_CONFIG"); p != "" {
		c.Path = p
	}
	f, err := os.Open(c.Path)
	if err != nil {
		return c
	}
	defer f.Close()
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		k, v, ok := strings.Cut(line, "=")
		if !ok {
			continue
		}
		k, v = strings.TrimSpace(k), strings.Trim(strings.TrimSpace(v), `"'`)
		num := func() float64 { x, _ := strconv.ParseFloat(v, 64); return x }
		switch k {
		case "interval":
			c.Interval = parseDur(v, c.Interval)
		case "persist_every":
			if n := int(num()); n > 0 {
				c.PersistEvery = n
			}
		case "data_dir":
			c.DataDir = v
		case "keep_days":
			if n := int(num()); n > 0 {
				c.KeepDays = n
			}
		case "mem_percent":
			c.MemPct = num()
		case "cpu_percent":
			c.CPUPct = num()
		case "io_pressure":
			c.IOPct = num()
		case "disk_percent":
			c.DiskPct = num()
		case "mem_for":
			c.MemFor = parseDur(v, c.MemFor)
		case "cpu_for":
			c.CPUFor = parseDur(v, c.CPUFor)
		case "io_for":
			c.IOFor = parseDur(v, c.IOFor)
		case "close_after":
			c.CloseAfter = parseDur(v, c.CloseAfter)
		case "webhook":
			c.Webhook = v
		case "telegram_token":
			c.TelegramToken = v
		case "telegram_chat":
			c.TelegramChat = v
		case "listen":
			c.Listen = v
		case "web":
			c.Web = v != "off" && v != "false" && v != "no" && v != "0"
		case "web_password":
			c.WebPassword = v
		case "project_roots":
			c.ProjectRoots = strings.Fields(v)
		case "project_days":
			if n := int(num()); n > 0 {
				c.ProjectDays = n
			}
		case "journal_max":
			c.JournalMax = v
		}
	}
	if c.Interval < time.Second {
		c.Interval = time.Second
	}
	return c
}

func parseDur(v string, def time.Duration) time.Duration {
	if n, err := strconv.Atoi(v); err == nil {
		return time.Duration(n) * time.Second
	}
	if d, err := time.ParseDuration(v); err == nil {
		return d
	}
	return def
}

const defaultConfigFile = `# إعدادات نظيف — عدّل وبعدين: sudo systemctl restart nadeef

# كل كم ثانية ياخذ قراءة (يحفظ وحدة من كل persist_every، ووقت الضغط يحفظ كل شي)
interval = 5
persist_every = 3
# كم يوم يحتفظ بالسجل
keep_days = 30

# متى يعتبر السيرفر مضغوط (النسبة، وكم لازم تستمر)
mem_percent = 90
mem_for = 30s
cpu_percent = 90
cpu_for = 60s
# ضغط القرص: نسبة الوقت اللي كل البرامج واقفة تنتظر القرص (PSI)
io_pressure = 20
io_for = 30s
disk_percent = 90

# تنبيهات (اختياري): Slack أو Discord أو Mattermost webhook
# webhook = https://hooks.slack.com/services/...
# أو تيليجرام
# telegram_token = 123456:ABC...
# telegram_chat = 123456789

# صفحة ويب للحوادث والسجل + /metrics لـ Grafana (اختياري، مقفول افتراضياً)
# افتحها من جهازك بـ: ssh -L 9877:127.0.0.1:9877 server  ثم http://localhost:9877
# listen = 127.0.0.1:9877
# لو تبي /metrics بس بدون الصفحة:
# web = off
# لو فتحتها للشبكة (listen = 0.0.0.0:9877) حط كلمة سر (اسم المستخدم: nadeef)
# web_password = غيّرني

# وين مشاريعك (لـ clean --projects)
project_roots = /srv /var/www /opt /home /root
project_days = 30
# أقصى حجم لسجلات journald بعد التنظيف
journal_max = 500M
`
