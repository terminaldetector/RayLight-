// Windows x64 only. No network, no elevation, no screen capture outside the game's own jpeg command.
// Build: GOOS=windows GOARCH=amd64 go build -trimpath -o Abaddon-Local.exe ./source/local_windows.go
package main

import (
	"archive/zip"
	"crypto/sha256"
	"debug/pe"
	"encoding/json"
	"fmt"
	"io"
	"math"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

var (
	user           = syscall.NewLazyDLL("user32.dll")
	foreground     = user.NewProc("GetForegroundWindow")
	windowPID      = user.NewProc("GetWindowThreadProcessId")
	mapKey         = user.NewProc("MapVirtualKeyW")
	keyEvent       = user.NewProc("keybd_event")
	messageBox     = user.NewProc("MessageBoxW")
	documents      = syscall.NewLazyDLL("shell32.dll").NewProc("SHGetFolderPathW")
	folder, output string
	report         strings.Builder
	samples        strings.Builder
)

func u16(s string) *uint16 { p, _ := syscall.UTF16PtrFromString(s); return p }
func dialog(s string, confirm bool) bool {
	flags := uintptr(0x40)
	if confirm {
		flags = 0x124
	}
	r, _, _ := messageBox.Call(0, uintptr(unsafe.Pointer(u16(s))), uintptr(unsafe.Pointer(u16("Abaddon • Локальная проверка f67fae0"))), flags)
	return r == 6
}
func note(f string, a ...any) { fmt.Fprintf(&report, f+"\r\n", a...); fmt.Printf(f+"\n", a...) }
func gamePath() string {
	if len(os.Args) == 2 {
		p, _ := filepath.Abs(os.Args[1])
		return p
	}
	var buf [260]uint16
	r, _, _ := documents.Call(0, 5, 0, 0, uintptr(unsafe.Pointer(&buf[0])))
	path := syscall.UTF16ToString(buf[:])
	if r != 0 || path == "" {
		path = filepath.Join(os.Getenv("USERPROFILE"), "Documents")
	}
	return filepath.Join(path, "by Decepticon", "Half-Life 2 Complete Edition", "hl2.exe")
}
func checkGame(game string) error {
	if !strings.EqualFold(filepath.Base(game), "hl2.exe") {
		return fmt.Errorf("Выберите именно hl2.exe")
	}
	for _, p := range []string{game, filepath.Join(filepath.Dir(game), "bin", "engine.dll")} {
		f, err := pe.Open(p)
		if err != nil {
			return fmt.Errorf("Файл недоступен или имеет другой формат: %s", p)
		}
		ok := f.Machine == pe.IMAGE_FILE_MACHINE_I386
		f.Close()
		if !ok {
			return fmt.Errorf("Эта сборка требует 32-битный файл: %s", p)
		}
	}
	return nil
}

const controls = `
exec abaddon_campaign_controls.cfg
abaddon_debug 1
d6_campaign_enabled 1
abaddon_chase 0
abaddon_cockpit 1
jpeg_quality 95
bind "F5" "jpeg"
bind "F6" "echo AB_SKIP_REQUEST; d6_skip_scene"
bind "F7" "echo AB_PAIR_REQUEST; d6_campaign_pair; abaddon_chase 0; abaddon_cockpit 1"
bind "F8" "echo AB_SAMPLE; abaddon_flight_status; d6_skipping_scene; host_timescale"
bind "F9" "echo AB_MAP; status; abaddon_flight_status"
bind "F11" "echo AB_END; quit"
bind "F10" "abaddon_level"
echo AB_LOCAL_F67FAE0
`

func stage(path string) error {
	data, err := os.ReadFile(filepath.Join(folder, "abaddon-build.json"))
	if err != nil {
		return err
	}
	if fmt.Sprintf("%x", sha256.Sum256(data)) != "030ebd07b726522a29ffe894cd4f21ea4c89404bc8bf6634aa754a88f6af58ed" {
		return fmt.Errorf("Повреждён манифест f67fae0")
	}
	var m struct {
		Files []struct{ Path, Sha256 string }
	}
	if err = json.Unmarshal(data, &m); err != nil {
		return err
	}
	if len(m.Files) != 205 {
		return fmt.Errorf("Неполный комплект мода")
	}
	for _, v := range m.Files {
		if !filepath.IsLocal(v.Path) {
			return fmt.Errorf("Неверное имя файла")
		}
		data, e := os.ReadFile(filepath.Join(folder, "abaddon_campaign", v.Path))
		if e != nil {
			return e
		}
		if fmt.Sprintf("%x", sha256.Sum256(data)) != v.Sha256 {
			return fmt.Errorf("Повреждён файл %s", v.Path)
		}
		dest := filepath.Join(path, v.Path)
		if e = os.MkdirAll(filepath.Dir(dest), 0700); e != nil {
			return e
		}
		if e = os.WriteFile(dest, data, 0600); e != nil {
			return e
		}
	}
	return os.WriteFile(filepath.Join(path, "cfg", "ab_local.cfg"), []byte(controls), 0600)
}

type run struct {
	name, dir string
	pid       uint32
	exited    chan struct{}
	offset    int64
	text      string
	failure   string
}

func (g *run) live() bool {
	select {
	case <-g.exited:
		return false
	default:
		return true
	}
}
func (g *run) focused() bool {
	var p uint32
	h, _, _ := foreground.Call()
	if h == 0 || !g.live() {
		return false
	}
	windowPID.Call(h, uintptr(unsafe.Pointer(&p)))
	return p == g.pid
}
func key(k uintptr, release bool) {
	code, _, _ := mapKey.Call(k, 0)
	flags := uintptr(0)
	if release {
		flags = 2
	}
	keyEvent.Call(k, code, flags, 0)
}
func (g *run) send(k uintptr) bool {
	if g.failure != "" {
		return false
	}
	if !g.focused() {
		g.failure = "Игра закрыта или потеряла фокус, ввод остановлен"
		return false
	}
	key(k, false)
	time.Sleep(48 * time.Millisecond)
	key(k, true)
	return true
}
func (g *run) read() {
	f, err := os.Open(filepath.Join(g.dir, "console.log"))
	if err != nil {
		return
	}
	defer f.Close()
	if _, err = f.Seek(g.offset, io.SeekStart); err != nil {
		return
	}
	data, _ := io.ReadAll(io.LimitReader(f, 2<<20))
	g.offset += int64(len(data))
	g.text += string(data)
}
func (g *run) probe() string {
	pos := len(g.text)
	if !g.send(0x77) {
		return ""
	}
	time.Sleep(100 * time.Millisecond)
	g.read()
	return g.text[pos:]
}

var flight = regexp.MustCompile(`ABADDON_FLIGHT ([01]) pos [^\r\n]*? ang ([-.0-9]+) ([-.0-9]+) ([-.0-9]+) requested [01]`)
var skipping = regexp.MustCompile(`(?i)d6_skipping_scene"?\s*(?:=|:)\s*"?([01])`)
var clock = regexp.MustCompile(`(?i)host_timescale"?\s*(?:=|:)\s*"?([.0-9]+)`)

func (g *run) ready() bool {
	limit := time.Now().Add(110 * time.Second)
	re := regexp.MustCompile(`(?im)\bmap\s*:\s*` + regexp.QuoteMeta(g.name) + `\b`)
	for g.live() && time.Now().Before(limit) {
		time.Sleep(850 * time.Millisecond)
		g.read()
		if !strings.Contains(g.text, "AB_LOCAL_F67FAE0") || !g.focused() {
			continue
		}
		if !g.send(0x78) {
			return false
		}
		time.Sleep(350 * time.Millisecond)
		g.read()
		if re.MatchString(g.text) && flight.MatchString(g.text) {
			return true
		}
	}
	g.failure = "Нет подтверждения карты и ABADDON_FLIGHT в console.log. Проверьте запуск HL2, окно игры и папки эпизодов."
	return false
}
func (g *run) shot(label string) {
	if g.failure != "" {
		return
	}
	dir := filepath.Join(g.dir, "screenshots")
	before, _ := os.ReadDir(dir)
	known := map[string]bool{}
	for _, v := range before {
		known[v.Name()] = true
	}
	if !g.send(0x74) {
		return
	}
	for i := 0; i < 16; i++ {
		time.Sleep(125 * time.Millisecond)
		current, _ := os.ReadDir(dir)
		for _, v := range current {
			if known[v.Name()] || !strings.EqualFold(filepath.Ext(v.Name()), ".jpg") || v.IsDir() {
				continue
			}
			data, e := os.ReadFile(filepath.Join(dir, v.Name()))
			if e != nil || len(data) < 512 || data[0] != 255 || data[1] != 216 || data[len(data)-2] != 255 || data[len(data)-1] != 217 {
				continue
			}
			name := g.name + "_" + label + ".jpg"
			if os.WriteFile(filepath.Join(output, name), data, 0600) == nil {
				note("Кадр игры: %s", name)
				return
			}
		}
	}
	note("Кадр %s не получен.", label)
}
func (g *run) episode() {
	time.Sleep(1500 * time.Millisecond)
	g.shot("01_before")
	before := g.probe()
	if !g.send(0x75) {
		return
	}
	active, done := false, false
	limit := time.Now().Add(36 * time.Second)
	for g.failure == "" && time.Now().Before(limit) {
		data := g.probe()
		state := skipping.FindAllStringSubmatch(data, -1)
		for _, m := range state {
			if m[1] == "1" {
				active = true
			} else if active {
				done = true
			}
		}
		if done || (!active && time.Until(limit) < 30*time.Second) {
			break
		}
		time.Sleep(120 * time.Millisecond)
	}
	time.Sleep(700 * time.Millisecond)
	after := g.probe()
	startMap := len(g.text)
	if !g.send(0x78) {
		return
	}
	time.Sleep(500 * time.Millisecond)
	g.read()
	maps := regexp.MustCompile(`(?im)\bmap\s*:\s*([a-z0-9_]+)`).FindAllStringSubmatch(g.text[startMap:], -1)
	same := len(maps) > 0 && maps[len(maps)-1][1] == g.name
	note("Пропуск: активен=%t, вернулся к обычному режиму=%t, карта повторно подтверждена=%t.", active, done, same)
	if !done {
		note("Завершение пропуска не подтверждено. Причиной может быть мгновенная реплика, отсутствие активной сцены или ожидание действия.")
	}
	if a, b := clock.FindStringSubmatch(before), clock.FindStringSubmatch(after); len(a) > 0 && len(b) > 0 {
		note("host_timescale до / после: %s / %s", a[1], b[1])
	}
	g.shot("02_after")
}
func num(s string) float64       { v, _ := strconv.ParseFloat(s, 64); return v }
func delta(x, y float64) float64 { return math.Remainder(x-y, 360) }
func (g *run) bank(k uintptr, label string, sign float64) {
	if !g.send(0x79) {
		return
	}
	time.Sleep(1200 * time.Millisecond)
	g.probe()
	start := len(g.text)
	if !g.focused() {
		g.failure = "Потерян фокус игры"
		return
	}
	t := time.Now()
	func() {
		key(k, false)
		defer key(k, true)
		for time.Since(t) < 3400*time.Millisecond && g.failure == "" {
			g.probe()
		}
	}()
	time.Sleep(300 * time.Millisecond)
	g.probe()
	var sum, last, peak, baseYaw, basePitch, drift float64
	n := 0
	for _, m := range flight.FindAllStringSubmatch(g.text[start:], -1) {
		if m[1] != "1" {
			continue
		}
		a, b, r := num(m[2]), num(m[3]), num(m[4])
		if n == 0 {
			basePitch = a
			baseYaw = b
		} else {
			d := delta(r, last)
			sum += d
			peak = math.Max(peak, math.Abs(d))
		}
		drift = math.Max(drift, math.Hypot(delta(a, basePitch), delta(b, baseYaw)))
		last = r
		n++
		fmt.Fprintf(&samples, "%s,%d,%.1f,%.1f,%.1f,%.1f\r\n", label, n, a, b, r, sum)
	}
	result := "НЕ ПОДТВЕРЖДЕНО"
	if n >= 10 && peak < 120 && sign*sum >= 360 && drift < 4 && g.failure == "" {
		result = "ПОДТВЕРЖДЕНО ПО УГЛАМ"
	}
	note("%s: %s. Крен %.1f°, отсчётов %d, отклонение носа %.1f°.", label, result, sum, n, drift)
}
func (g *run) lab() {
	if !g.send(0x76) {
		return
	}
	time.Sleep(1500 * time.Millisecond)
	active := false
	for i := 0; i < 8; i++ {
		if strings.Contains(g.probe(), "ABADDON_FLIGHT 1 ") {
			active = true
			break
		}
	}
	if !active {
		note("Свободный полёт не подтверждён. Пропущен ввод Shift/F.")
		g.shot("flight_unconfirmed")
		return
	}
	g.shot("01_center")
	if !g.send('K') {
		return
	}
	g.shot("02_after_K")
	note("Оценить визуально по 01_center и 02_after_K: обе пушки должны быть по центру внизу, прицел свободен.")
	g.bank(0xa0, "Shift", -1)
	g.bank('F', "F", 1)
}
func (g *run) execute(game string) bool {
	note("\nКарта %s", g.name)
	if err := stage(g.dir); err != nil {
		note("Не удалось подготовить копию мода: %v", err)
		return false
	}
	cmd := exec.Command(game, "-game", g.dir, "-novid", "-windowed", "-w", "1280", "-h", "720", "-condebug", "+exec", "ab_local.cfg", "+map", g.name)
	cmd.Dir = filepath.Dir(game)
	if err := cmd.Start(); err != nil {
		note("Ошибка запуска: %v", err)
		return false
	}
	g.pid = uint32(cmd.Process.Pid)
	g.exited = make(chan struct{})
	go func() { cmd.Wait(); close(g.exited) }()
	if g.ready() {
		note("Получены статус карты и телеметрия мода.")
		if g.name == "d6_native_flightlab" {
			g.lab()
		} else {
			g.episode()
		}
		if g.failure == "" && g.send(0x7a) {
			select {
			case <-g.exited:
			case <-time.After(14 * time.Second):
				g.failure = "Игра осталась открыта. Завершите её вручную."
			}
		}
	}
	if g.failure != "" {
		note("%s", g.failure)
	}
	if g.live() {
		note("Остановлено без принудительного закрытия процесса.")
		return false
	}
	time.Sleep(time.Second)
	return true
}
func bundle() error {
	if err := os.WriteFile(filepath.Join(output, "report.txt"), []byte("\xef\xbb\xbf"+report.String()), 0600); err != nil {
		return err
	}
	if err := os.WriteFile(filepath.Join(output, "angles.csv"), []byte(samples.String()), 0600); err != nil {
		return err
	}
	files, err := os.ReadDir(output)
	if err != nil {
		return err
	}
	out, err := os.OpenFile(output+".zip", os.O_CREATE|os.O_WRONLY|os.O_EXCL, 0600)
	if err != nil {
		return err
	}
	defer out.Close()
	z := zip.NewWriter(out)
	for _, file := range files {
		if file.IsDir() || file.Type()&os.ModeSymlink != 0 {
			continue
		}
		n := file.Name()
		if !strings.HasSuffix(n, ".jpg") && n != "report.txt" && n != "angles.csv" {
			continue
		}
		data, e := os.ReadFile(filepath.Join(output, n))
		if e != nil {
			return e
		}
		w, e := z.Create(n)
		if e != nil {
			return e
		}
		if _, e = w.Write(data); e != nil {
			return e
		}
	}
	return z.Close()
}
func main() {
	exe, err := os.Executable()
	if err != nil {
		return
	}
	folder = filepath.Dir(exe)
	game := gamePath()
	if err = checkGame(game); err != nil {
		dialog(err.Error()+"\n\nРаспакуйте архив целиком. Если игра лежит в другом месте, перетащите её 32-битный hl2.exe на Abaddon-Local.exe.", false)
		return
	}
	if !dialog("Запустить локальную проверку?\n\n"+game+"\n\nОткроются два эпизода и полигон в отдельных сеансах. Игра получит клавиши проверки только в активном окне. Не трогайте мышь и клавиатуру. Для остановки переключитесь на другое окно во время замера.\n\nЗакройте другие экземпляры HL2. Кадры и отчёт останутся рядом с программой. Ничего не отправляется.", true) {
		return
	}
	session, err := os.MkdirTemp(folder, "Local-")
	if err != nil {
		dialog("Распакуйте комплект в папку с разрешением на запись.", false)
		return
	}
	output = filepath.Join(session, "Results")
	if err = os.Mkdir(output, 0700); err != nil {
		dialog(err.Error(), false)
		return
	}
	note("Half-Life: Abaddon · f67fae0 · %s", time.Now().Format(time.RFC3339))
	note("Источник: данные локальной игры. Факт включения пропуска не доказывает, что пройдены все сценарные события.")
	samples.WriteString("key,sample,pitch,yaw,roll,total_roll\r\n")
	for _, name := range []string{"ep1_citadel_00", "ep2_outland_01", "d6_native_flightlab"} {
		g := run{name: name, dir: filepath.Join(session, name, "abaddon_campaign")}
		if !g.execute(game) {
			break
		}
	}
	if err = bundle(); err != nil {
		dialog("Не удалось собрать архив. Отчёт и кадры в "+output+"\n"+err.Error(), false)
		return
	}
	dialog("Локальная проверка остановлена или завершена. Итог и кадры в файле\n"+output+".zip\n\nСмотрите report.txt. Если нужна оценка кадров, прикрепите Results.zip к чату.", false)
}
