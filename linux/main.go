// Nadeef for Linux servers: keeps a history of CPU, RAM and disk pressure,
// records an incident with its cause whenever the server is under pressure,
// lists open ports, and cleans developer and Docker leftovers safely.
package main

import (
	"flag"
	"fmt"
	"os"
)

var version = "0.1.0"

func main() {
	if len(os.Args) < 2 {
		usage()
		return
	}
	cmd, args := os.Args[1], os.Args[2:]
	cfg := LoadConfig()
	var err error
	switch cmd {
	case "agent":
		err = runAgent(cfg)
	case "status", "now", "s":
		err = cmdStatus(cfg)
	case "history", "h":
		err = cmdHistory(cfg, args)
	case "incidents", "i":
		err = cmdIncidents(cfg, args)
	case "why", "w":
		err = cmdWhy(cfg, args)
	case "ports", "p":
		err = cmdPorts(cfg, args)
	case "stop":
		err = cmdStop(cfg, args)
	case "clean", "c":
		err = cmdClean(cfg, args)
	case "install":
		err = cmdInstall(cfg, args)
	case "uninstall":
		err = cmdUninstall(args)
	case "version", "-v", "--version":
		fmt.Println("nadeef", version)
	case "help", "-h", "--help":
		usage()
	default:
		fmt.Fprintln(os.Stderr, "أمر غير معروف:", cmd)
		usage()
		os.Exit(2)
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "خطأ:", err)
		os.Exit(1)
	}
}

func usage() {
	fmt.Print(`nadeef ` + version + ` — نظيف للسيرفرات

المراقبة والسجل:
  nadeef status                  حالة السيرفر الحين + أكثر البرامج استهلاكاً
  nadeef history [--since 24h]   سجل الاستهلاك بالساعة (أو --since 2h / 7d)
  nadeef incidents [--since 7d]  كل مرة انضغط فيها السيرفر، مع السبب
  nadeef why <وقت|رقم الحادثة>    إيش كان يصير ذاك الوقت وليش
                                 أمثلة: why 03:12   why "2026-12-10 14:30"   why 2h   why 1213-031205

البورتات:
  nadeef ports [--all]           البورتات المفتوحة: مين فاتحها، من أي مشروع أو حاوية
  nadeef stop <port> [-y]        يقفل اللي فاتح البورت بالطريقة الصح (حاوية/خدمة/عملية)

التنظيف:
  nadeef clean                   تقرير بس: إيش ينفع ينحذف وكم يوفّر (ما يحذف شي)
  nadeef clean --yes             ينظّف الآمن (كاش Docker build، صور بدون اسم، سجلات قديمة، كاش npm/pip...)
  nadeef clean --yes --all       + اللي يتنزّل من جديد (Playwright، Gradle، Maven، pnpm store)
  nadeef clean --projects        + مخلّفات المشاريع القديمة (node_modules، .venv، target) اللي مو شغّالة
  خيارات: --dry-run  --days 30

التثبيت:
  sudo nadeef install [--auto-clean]   يثبّت المراقبة كخدمة systemd (و تنظيف أسبوعي لو تبي)
  sudo nadeef uninstall [--purge]

الإعدادات في /etc/nadeef.conf
`)
}

// parseArgs parses flags that may come before or after positional arguments.
func parseArgs(fs *flag.FlagSet, args []string) []string {
	var pos []string
	for {
		_ = fs.Parse(args)
		rest := fs.Args()
		if len(rest) == 0 {
			return pos
		}
		pos = append(pos, rest[0])
		args = rest[1:]
	}
}
