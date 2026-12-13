package main

import (
	"flag"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
)

const unitAgent = `[Unit]
Description=Nadeef — server history and pressure causes
After=network.target docker.service

[Service]
ExecStart=/usr/local/bin/nadeef agent
Restart=always
RestartSec=5
Nice=10
IOSchedulingClass=idle
MemoryMax=256M

[Install]
WantedBy=multi-user.target
`

const unitClean = `[Unit]
Description=Nadeef weekly safe cleanup

[Service]
Type=oneshot
Nice=19
IOSchedulingClass=idle
ExecStart=/usr/local/bin/nadeef clean --yes --quiet
`

const unitTimer = `[Unit]
Description=Nadeef weekly safe cleanup

[Timer]
OnCalendar=Sun 04:00
RandomizedDelaySec=1h
Persistent=true

[Install]
WantedBy=timers.target
`

func cmdInstall(cfg Config, args []string) error {
	fs := flag.NewFlagSet("install", flag.ExitOnError)
	autoClean := fs.Bool("auto-clean", false, "تنظيف آمن كل أسبوع")
	parseArgs(fs, args)
	if os.Geteuid() != 0 {
		return fmt.Errorf("التثبيت يحتاج sudo:  sudo %s install", os.Args[0])
	}
	if _, err := exec.LookPath("systemctl"); err != nil {
		return fmt.Errorf("ما لقيت systemd. شغّل المراقبة بنفسك: nadeef agent")
	}
	self, err := os.Executable()
	if err != nil {
		return err
	}
	self, _ = filepath.EvalSymlinks(self)
	const bin = "/usr/local/bin/nadeef"
	if self != bin {
		if err := copyFile(self, bin, 0o755); err != nil {
			return err
		}
		fmt.Println("✓", bin)
	}
	if _, err := os.Stat(cfg.Path); os.IsNotExist(err) {
		if err := os.WriteFile(cfg.Path, []byte(defaultConfigFile), 0o644); err != nil {
			return err
		}
		fmt.Println("✓", cfg.Path, "(الإعدادات والتنبيهات)")
	}
	write := func(p, c string) error {
		if err := os.WriteFile(p, []byte(c), 0o644); err != nil {
			return err
		}
		fmt.Println("✓", p)
		return nil
	}
	if err := write("/etc/systemd/system/nadeef.service", unitAgent); err != nil {
		return err
	}
	units := []string{"nadeef.service"}
	if *autoClean {
		write("/etc/systemd/system/nadeef-clean.service", unitClean)
		write("/etc/systemd/system/nadeef-clean.timer", unitTimer)
		units = append(units, "nadeef-clean.timer")
	}
	run("systemctl", "daemon-reload")
	if err := run("systemctl", append([]string{"enable", "--now"}, units...)...); err != nil {
		return err
	}
	run("systemctl", "restart", "nadeef.service")
	fmt.Println(`
✨ نظيف يراقب الحين. جرّب:
   nadeef status        الحالة الحين
   nadeef history       السجل بالساعة
   nadeef incidents     كل مرة انضغط فيها السيرفر وليش
   nadeef clean         إيش ينفع ينحذف

للتنبيهات (Slack/Discord/Telegram) أو Grafana: عدّل /etc/nadeef.conf وبعدين  sudo systemctl restart nadeef`)
	if *autoClean {
		fmt.Println("التنظيف الآمن يشتغل كل أحد الساعة 4 الفجر.")
	}
	return nil
}

func cmdUninstall(args []string) error {
	fs := flag.NewFlagSet("uninstall", flag.ExitOnError)
	purge := fs.Bool("purge", false, "احذف السجل والإعدادات بعد")
	parseArgs(fs, args)
	if os.Geteuid() != 0 {
		return fmt.Errorf("يحتاج sudo")
	}
	run("systemctl", "disable", "--now", "nadeef.service", "nadeef-clean.timer")
	for _, p := range []string{"/etc/systemd/system/nadeef.service", "/etc/systemd/system/nadeef-clean.service", "/etc/systemd/system/nadeef-clean.timer"} {
		os.Remove(p)
	}
	run("systemctl", "daemon-reload")
	if *purge {
		cfg := LoadConfig()
		os.RemoveAll(cfg.DataDir)
		os.Remove(cfg.Path)
		os.Remove("/usr/local/bin/nadeef")
		fmt.Println("✓ انحذف كل شي.")
	} else {
		fmt.Println("✓ وقفت المراقبة. السجل باقي في /var/lib/nadeef (احذفه بـ --purge).")
	}
	return nil
}

func run(name string, args ...string) error {
	out, err := exec.Command(name, args...).CombinedOutput()
	if err != nil {
		return fmt.Errorf("%s %v: %s", name, args, out)
	}
	return nil
}

func copyFile(src, dst string, mode os.FileMode) error {
	in, err := os.Open(src)
	if err != nil {
		return err
	}
	defer in.Close()
	tmp := dst + ".tmp"
	out, err := os.OpenFile(tmp, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, mode)
	if err != nil {
		return err
	}
	if _, err := io.Copy(out, in); err != nil {
		out.Close()
		return err
	}
	out.Close()
	return os.Rename(tmp, dst)
}
