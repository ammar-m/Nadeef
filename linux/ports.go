package main

import (
	"bufio"
	"encoding/hex"
	"flag"
	"fmt"
	"net"
	"os"
	"os/exec"
	"sort"
	"strconv"
	"strings"
	"syscall"
	"time"
)

type listener struct {
	proto string
	addr  string
	port  int
	inode string
	pid   int
	comm  string
	cmd   string
	cwd   string
	owner string // container / service / program label
	kind  string // c s p
	cid   string
	unit  string
	tech  string
}

func parseHexAddr(s string) (string, int) {
	ipHex, portHex, _ := strings.Cut(s, ":")
	port, _ := strconv.ParseInt(portHex, 16, 32)
	b, _ := hex.DecodeString(ipHex)
	// the kernel prints each 32-bit word in host (little-endian) order
	for i := 0; i+4 <= len(b); i += 4 {
		b[i], b[i+1], b[i+2], b[i+3] = b[i+3], b[i+2], b[i+1], b[i]
	}
	return net.IP(b).String(), int(port)
}

func readListeners(udp bool) []listener {
	var out []listener
	files := []string{"tcp", "tcp6"}
	if udp {
		files = append(files, "udp", "udp6")
	}
	seen := map[string]bool{}
	for _, f := range files {
		fh, err := os.Open("/proc/net/" + f)
		if err != nil {
			continue
		}
		sc := bufio.NewScanner(fh)
		sc.Scan()
		for sc.Scan() {
			x := strings.Fields(sc.Text())
			if len(x) < 10 {
				continue
			}
			isUDP := strings.HasPrefix(f, "udp")
			if (!isUDP && x[3] != "0A") || (isUDP && x[3] != "07") {
				continue
			}
			addr, port := parseHexAddr(x[1])
			proto := strings.TrimSuffix(f, "6")
			k := fmt.Sprintf("%s/%s/%d", proto, addr, port)
			if seen[k] {
				continue
			}
			seen[k] = true
			out = append(out, listener{proto: proto, addr: addr, port: port, inode: x[9]})
		}
		fh.Close()
	}
	return out
}

func socketOwners() map[string]int {
	m := map[string]int{}
	for _, pid := range listPIDs() {
		dir := "/proc/" + strconv.Itoa(pid) + "/fd"
		ents, err := os.ReadDir(dir)
		if err != nil {
			continue
		}
		for _, e := range ents {
			l, err := os.Readlink(dir + "/" + e.Name())
			if err == nil && strings.HasPrefix(l, "socket:[") {
				m[l[8:len(l)-1]] = pid
			}
		}
	}
	return m
}

var techs = []struct{ needle, name string }{
	{"next", "Next.js"}, {"vite", "Vite"}, {"nuxt", "Nuxt"}, {"nest", "NestJS"}, {"expo", "Expo"},
	{"remix", "Remix"}, {"astro", "Astro"}, {"uvicorn", "FastAPI/Uvicorn"}, {"gunicorn", "Gunicorn"},
	{"manage.py", "Django"}, {"flask", "Flask"}, {"puma", "Rails/Puma"}, {"rails", "Rails"},
	{"php-fpm", "PHP-FPM"}, {"artisan", "Laravel"}, {"nginx", "Nginx"}, {"caddy", "Caddy"},
	{"traefik", "Traefik"}, {"apache2", "Apache"}, {"httpd", "Apache"}, {"postgres", "PostgreSQL"},
	{"mysqld", "MySQL"}, {"mariadbd", "MariaDB"}, {"redis", "Redis"}, {"mongod", "MongoDB"},
	{"rabbitmq", "RabbitMQ"}, {"beam.smp", "Erlang"}, {"java", "Java"}, {"bun", "Bun"}, {"deno", "Deno"},
	{"node", "Node.js"}, {"python", "Python"}, {"ruby", "Ruby"}, {"sshd", "SSH"}, {"dockerd", "Docker"},
	{"docker-proxy", "Docker"}, {"systemd-resolve", "DNS"},
}

func guessTech(comm, cmd string) string {
	s := strings.ToLower(comm + " " + cmd)
	for _, t := range techs {
		if strings.Contains(s, t.needle) {
			return t.name
		}
	}
	return ""
}

func isLocal(addr string) bool {
	ip := net.ParseIP(addr)
	return ip != nil && ip.IsLoopback()
}

func collectPorts(udp bool) []listener {
	ls := readListeners(udp)
	owners := socketOwners()
	dk := NewDocker()
	pubPorts := map[int]dockerCtr{}
	for _, c := range dk.Containers(0) {
		for _, p := range c.Ports {
			if p.PublicPort > 0 {
				pubPorts[p.PublicPort] = c
			}
		}
	}
	for i := range ls {
		l := &ls[i]
		l.pid = owners[l.inode]
		if l.pid > 0 {
			if p, ok := readProcStat(l.pid); ok {
				m := loadMeta(p)
				l.comm, l.cmd, l.cwd, l.kind, l.cid, l.unit = p.comm, m.cmd, m.cwd, m.kind, m.cid, m.unit
			}
		}
		if c, ok := pubPorts[l.port]; ok && (l.pid == 0 || l.comm == "docker-proxy" || l.comm == "dockerd") {
			l.kind, l.cid, l.owner = "c", c.ID, "حاوية "+c.Name()
			l.tech = guessTech(c.Image, c.Image)
			if l.tech == "" {
				l.tech = c.Image
			}
			continue
		}
		l.tech = guessTech(l.comm, l.cmd)
		switch l.kind {
		case "c":
			l.owner = "حاوية " + dk.Name(l.cid)
		case "s":
			l.owner = "خدمة " + trimUnit(l.unit)
		case "p":
			l.owner = l.comm
		default:
			l.owner = "؟ (شغّل بـ sudo)"
		}
	}
	sort.Slice(ls, func(a, b int) bool { return ls[a].port < ls[b].port })
	return ls
}

func cmdPorts(cfg Config, args []string) error {
	fs := flag.NewFlagSet("ports", flag.ExitOnError)
	udp := fs.Bool("udp", false, "اعرض UDP بعد")
	parseArgs(fs, args)
	ls := collectPorts(*udp)
	fmt.Printf("%-6s %-5s %-10s %-28s %-16s %-7s %s\n", "البورت", "", "الوصول", "مين فاتحه", "التقنية", "PID", "المجلد")
	open := 0
	for _, l := range ls {
		access := "🔒 محلي"
		if !isLocal(l.addr) {
			access = "🌐 للشبكة"
			open++
		}
		pid := ""
		if l.pid > 0 {
			pid = strconv.Itoa(l.pid)
		}
		fmt.Printf("%-6d %-5s %-10s %-28s %-16s %-7s %s\n", l.port, l.proto, access, truncate(l.owner, 28), truncate(l.tech, 16), pid, shortDir(l.cwd))
	}
	if open > 0 {
		fmt.Printf("\n🌐 %d بورت مفتوح للشبكة — تأكد إن الجدار الناري (ufw/security group) يسكّر اللي ما تبيه.\n", open)
		fmt.Println("   ملاحظة: بورتات Docker المنشورة (-p) تتخطى ufw. استخدم 127.0.0.1:PORT:PORT لو تبيها محلية.")
	}
	if os.Geteuid() != 0 {
		fmt.Println("(شغّله بـ sudo عشان تعرف مين فاتح كل بورت)")
	}
	fmt.Println("للقفل: sudo nadeef stop <البورت>")
	return nil
}

func cmdStop(cfg Config, args []string) error {
	fs := flag.NewFlagSet("stop", flag.ExitOnError)
	yes := fs.Bool("y", false, "بدون سؤال")
	pos := parseArgs(fs, args)
	if len(pos) == 0 {
		return fmt.Errorf("اكتب رقم البورت: nadeef stop 3000")
	}
	port, err := strconv.Atoi(pos[0])
	if err != nil {
		return fmt.Errorf("رقم بورت غير صحيح: %s", pos[0])
	}
	var target *listener
	for _, l := range collectPorts(true) {
		if l.port == port {
			l := l
			target = &l
			break
		}
	}
	if target == nil {
		return fmt.Errorf("ما فيه شي فاتح البورت %d", port)
	}
	if target.kind == "" {
		return fmt.Errorf("ما أقدر أعرف مين فاتح البورت %d — شغّل بـ sudo", port)
	}
	desc := target.owner
	if target.cmd != "" && target.kind == "p" {
		desc += " — " + truncate(target.cmd, 80)
	}
	fmt.Printf("البورت %d: %s\n", port, desc)
	if under := supervisorOf(target.pid); under != "" {
		fmt.Printf("⚠️ هذا شغّال تحت %s وراح يرجع يشتغل. الأفضل توقفه من هناك (مثلاً: pm2 stop <الاسم>).\n", under)
	}
	if !*yes && !confirm("أقفله؟") {
		fmt.Println("ما سوّيت شي.")
		return nil
	}
	switch target.kind {
	case "c":
		if err := NewDocker().do("POST", "/containers/"+target.cid+"/stop", nil); err != nil {
			return err
		}
		fmt.Println("✓ وقفت الحاوية (بياناتها ما انحذفت).")
	case "s":
		if out, err := exec.Command("systemctl", "stop", target.unit).CombinedOutput(); err != nil {
			return fmt.Errorf("systemctl stop %s: %s", target.unit, strings.TrimSpace(string(out)))
		}
		fmt.Printf("✓ وقفت الخدمة %s. (لو تبيها ما ترجع مع التشغيل: sudo systemctl disable %s)\n", target.unit, target.unit)
	default:
		if err := syscall.Kill(target.pid, syscall.SIGTERM); err != nil {
			return err
		}
		for k := 0; k < 25; k++ {
			time.Sleep(200 * time.Millisecond)
			if syscall.Kill(target.pid, 0) != nil {
				fmt.Println("✓ انقفل.")
				return nil
			}
		}
		syscall.Kill(target.pid, syscall.SIGKILL)
		fmt.Println("✓ ما استجاب خلال 5 ثواني، فانقفل بالقوة.")
	}
	return nil
}

func supervisorOf(pid int) string {
	for i := 0; i < 10 && pid > 1; i++ {
		p, ok := readProcStat(pid)
		if !ok {
			return ""
		}
		c := strings.ToLower(p.comm)
		for _, s := range []string{"pm2", "supervisord", "forever", "nodemon"} {
			if strings.Contains(c, s) {
				return p.comm
			}
		}
		pid = p.ppid
	}
	return ""
}

func confirm(q string) bool {
	fmt.Print(q + " (y/N) ")
	var a string
	fmt.Scanln(&a)
	a = strings.ToLower(strings.TrimSpace(a))
	return a == "y" || a == "yes" || a == "ن" || a == "نعم"
}
