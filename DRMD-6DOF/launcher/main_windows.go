//go:build windows

package main

// Native Windows launcher. The BSP decoder is linked into the executable.
// Steam supplies the game clients. No elevated process is requested.
import (
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"syscall"
	"time"
	"unsafe"
)

var (
	user32                     = syscall.NewLazyDLL("user32.dll")
	kernel32                   = syscall.NewLazyDLL("kernel32.dll")
	gdi32                      = syscall.NewLazyDLL("gdi32.dll")
	shell32                    = syscall.NewLazyDLL("shell32.dll")
	ole32                      = syscall.NewLazyDLL("ole32.dll")
	advapi32                   = syscall.NewLazyDLL("advapi32.dll")
	createWindow               = user32.NewProc("CreateWindowExW")
	sendMessage                = user32.NewProc("SendMessageW")
	setWindowText              = user32.NewProc("SetWindowTextW")
	getWindowText              = user32.NewProc("GetWindowTextW")
	messageBox                 = user32.NewProc("MessageBoxW")
	mainWindow, instance, font uintptr
	controls                   = map[int]uintptr{}
	uiScale                    = 1.0
	bundleRoot                 string
	buildRevision              = "development"
	prefs                      preferences
	detected                   []Installation
	steamRoots                 []string
	busy                       bool
	smokeUI                    bool
	workResult                 string
	workUpdate                 string
	campaignUpdateRoot         string
	resultMu                   sync.Mutex
)

const (
	idTarget       = 101
	idPath         = 102
	idDetect       = 103
	idBrowse       = 104
	idMap          = 105
	idGraphics     = 106
	idResolution   = 107
	idWindowed     = 108
	idConsole      = 109
	idStatus       = 110
	idModeInfo     = 111
	idMaterial     = 112
	idNativeLabel  = 113
	idNativePath   = 114
	idBrowseNative = 115
	idInstallRun   = 201
	idInstall      = 202
	idRun          = 203
	idRollback     = 204
	idOpen         = 205
	idDiagnostics  = 206
	idUpdate       = 207
	idRelease      = 208
	idGeoBSP       = 209
	wmFinished     = 0x8001
)

type point struct{ X, Y int32 }
type winMessage struct {
	Window         uintptr
	Message        uint32
	WParam, LParam uintptr
	Time           uint32
	Point          point
	Private        uint32
}
type windowClass struct {
	Size, Style                        uint32
	WndProc                            uintptr
	ClassExtra, WindowExtra            int32
	Instance, Icon, Cursor, Background uintptr
	MenuName, ClassName                *uint16
	SmallIcon                          uintptr
}
type browseInfo struct {
	Owner, Root        uintptr
	DisplayName, Title *uint16
	Flags              uint32
	Callback, Param    uintptr
	Image              int32
}

func wide(s string) *uint16 { p, _ := syscall.UTF16PtrFromString(s); return p }
func send(h uintptr, m uint32, w, l uintptr) uintptr {
	r, _, _ := sendMessage.Call(h, uintptr(m), w, l)
	return r
}
func textOf(h uintptr) string {
	n, _, _ := user32.NewProc("GetWindowTextLengthW").Call(h)
	b := make([]uint16, n+1)
	getWindowText.Call(h, uintptr(unsafe.Pointer(&b[0])), uintptr(len(b)))
	return syscall.UTF16ToString(b)
}
func setText(h uintptr, s string) { setWindowText.Call(h, uintptr(unsafe.Pointer(wide(s)))) }
func status(s string)             { setText(controls[idStatus], strings.ReplaceAll(s, "\n", "\r\n")) }
func choice(id int) int           { return int(int32(send(controls[id], 0x0147, 0, 0))) }
func setChoice(id, index int)     { send(controls[id], 0x014E, uintptr(index), 0) }
func checked(id int) bool         { return send(controls[id], 0x00F0, 0, 0) == 1 }
func check(id int, v bool) {
	n := uintptr(0)
	if v {
		n = 1
	}
	send(controls[id], 0x00F1, n, 0)
}
func scaled(n int) uintptr { return uintptr(int(float64(n) * uiScale)) }

func control(class, title string, id, x, y, w, h int, style uintptr) uintptr {
	handle, _, e := createWindow.Call(0, uintptr(unsafe.Pointer(wide(class))), uintptr(unsafe.Pointer(wide(title))),
		0x50000000|style, scaled(x), scaled(y), scaled(w), scaled(h), mainWindow, uintptr(id), instance, 0)
	if handle == 0 {
		panic(fmt.Sprintf("CreateWindow %d: %v", id, e))
	}
	if id != 0 {
		controls[id] = handle
	}
	send(handle, 0x0030, font, 1)
	return handle
}
func combo(id, x, y, w int, items []string, editable bool) {
	style := uintptr(0x00200000 | 0x00010000 | 3)
	if editable {
		style = 0x00200000 | 0x00010000 | 2
	}
	h := control("COMBOBOX", "", id, x, y, w, 240, style)
	for _, s := range items {
		send(h, 0x0143, 0, uintptr(unsafe.Pointer(wide(s))))
	}
	setChoice(id, 0)
}
func label(s string, x, y, w, h int) { control("STATIC", s, 0, x, y, w, h, 0) }

func selectedTarget() Target {
	switch choice(idTarget) {
	case 1:
		return TargetHL2
	case 2:
		return TargetHL2Native
	case 3:
		return TargetHL2Campaign
	}
	return TargetGMod
}
func selectedOptions() LaunchOptions {
	maps := targetMaps(selectedTarget())
	graphics := []string{"default", "balanced", "high"}
	mi, gi := choice(idMap), choice(idGraphics)
	if mi < 0 || mi >= len(maps) {
		mi = 0
	}
	if gi < 0 || gi >= len(graphics) {
		gi = 0
	}
	o := LaunchOptions{Map: maps[mi].name, Graphics: graphics[gi], Windowed: checked(idWindowed), Console: checked(idConsole)}
	switch choice(idResolution) {
	case 1:
		o.Width, o.Height = 1280, 720
	case 2:
		o.Width, o.Height = 1920, 1080
	case 3:
		o.Width, o.Height = 2560, 1440
	}
	return o
}
func rememberTarget() {
	switch prefs.Target {
	case TargetHL2:
		prefs.HL2Path = textOf(controls[idPath])
	case TargetHL2Native:
		prefs.SDKPath = textOf(controls[idPath])
		prefs.NativeModPath = textOf(controls[idNativePath])
	case TargetHL2Campaign:
		prefs.CampaignPath = textOf(controls[idPath])
		prefs.CampaignMod = textOf(controls[idNativePath])
	default:
		prefs.GModPath = textOf(controls[idPath])
	}
	saved := targetPreferences{
		MapIndex: choice(idMap), GraphicsIndex: choice(idGraphics), ResolutionIndex: choice(idResolution),
		Windowed: checked(idWindowed), Console: checked(idConsole),
	}
	prefs.Profiles[prefs.Target] = saved
	prefs.targetPreferences = saved
}

func setTargetControls() {
	native := prefs.Target == TargetHL2Native
	campaign := prefs.Target == TargetHL2Campaign
	showNative, showMaterial, install := uintptr(0), uintptr(5), uintptr(1)
	if native || campaign {
		showNative, showMaterial = 5, 0
	}
	if native {
		install = 0
	}
	showWindow := user32.NewProc("ShowWindow")
	showWindow.Call(controls[idMaterial], showMaterial)
	var allowGeo uintptr
	if selectedTarget() != TargetHL2 {
		allowGeo = 1
	}
	user32.NewProc("EnableWindow").Call(controls[idGeoBSP], allowGeo)
	var showUpdate, showRelease uintptr
	if campaign {
		showUpdate = 5
		if campaignUpdateRoot != "" {
			showRelease = 5
		}
	}
	showWindow.Call(controls[idUpdate], showUpdate)
	showWindow.Call(controls[idRelease], showRelease)
	for _, id := range []int{idNativeLabel, idNativePath, idBrowseNative} {
		showWindow.Call(controls[id], showNative)
	}
	for _, id := range []int{idInstallRun, idInstall, idRollback} {
		user32.NewProc("EnableWindow").Call(controls[id], install)
	}
	if native {
		refreshNativeAvailability()
	} else {
		user32.NewProc("EnableWindow").Call(controls[idRun], 1)
	}
}
func refreshNativeAvailability() {
	if busy || prefs.Target != TargetHL2Native || controls[idRun] == 0 {
		return
	}
	i, err := resolveInstallation()
	if err == nil {
		_, err = validateNativeLaunch(i)
	}
	var enabled uintptr
	statusLine := "Требуются SDK Base 2013 SP и мод abaddon_native. Подробности в «Диагностике»."
	if err == nil {
		enabled = 1
		statusLine = "Мод найден. Для кампании установите Half-Life 2 в Steam и выберите главу в списке «Старт»."
	}
	user32.NewProc("EnableWindow").Call(controls[idRun], enabled)
	setText(controls[idModeInfo], statusLine)
}
func chooseTarget() {
	t := selectedTarget()
	prefs.Target = t
	send(controls[idPath], 0x014B, 0, 0)
	for _, i := range detected {
		if i.Target == t || (t == TargetHL2Campaign && i.Target == TargetHL2) {
			send(controls[idPath], 0x0143, 0, uintptr(unsafe.Pointer(wide(i.Root))))
		}
	}
	path := prefs.GModPath
	if t == TargetHL2 {
		path = prefs.HL2Path
	} else if t == TargetHL2Native {
		path = prefs.SDKPath
	} else if t == TargetHL2Campaign {
		path = prefs.CampaignPath
		if path == "" {
			path = prefs.HL2Path
		}
	}
	if path != "" {
		setText(controls[idPath], path)
	} else if send(controls[idPath], 0x0146, 0, 0) > 0 {
		setChoice(idPath, 0)
	}
	modPath := prefs.NativeModPath
	if t == TargetHL2Campaign {
		modPath = prefs.CampaignMod
	}
	// The portable campaign ships both DLLs next to this launcher. Preserve
	// an explicitly selected, compatible mod when switching between profiles.
	if t == TargetHL2Native && !nativeSourceModule(filepath.Join(modPath, "bin", "server.dll"), "d6_campaign_enabled") {
		bundled := filepath.Join(bundleRoot, "abaddon_native")
		if regularFile(filepath.Join(bundled, "gameinfo.txt")) == nil {
			modPath = bundled
		}
	}
	if t == TargetHL2Native && modPath == "" {
		for _, i := range detected {
			if i.Target == t && strings.EqualFold(i.Root, textOf(controls[idPath])) {
				modPath = i.NativeRoot
				break
			}
		}
	}
	setText(controls[idNativePath], modPath)
	send(controls[idMap], 0x014B, 0, 0)
	for _, option := range targetMaps(t) {
		send(controls[idMap], 0x0143, 0, uintptr(unsafe.Pointer(wide(option.label))))
	}
	saved := prefs.Profiles[t]
	for id, value := range map[int]int{idMap: saved.MapIndex, idGraphics: saved.GraphicsIndex, idResolution: saved.ResolutionIndex} {
		if n := int(send(controls[id], 0x0146, 0, 0)); value < 0 || value >= n {
			value = 0
		}
		setChoice(id, value)
	}
	check(idWindowed, saved.Windowed)
	check(idConsole, saved.Console)
	info := "GMod: 6DOF, оружие, мины и 3 саппорта Granada. Запуск через установленный клиент."
	if t == TargetHL2 {
		info = "HL2 · content-only: просмотр карт и моделей через клиент Half-Life 2."
	} else if t == TargetHL2Campaign {
		info = "hl2.exe (Win32) · F4 — главы HL2 и обоих эпизодов · V — полёт · F6 — бой · P — фазовая пушка"
	}
	setText(controls[idModeInfo], info)
	setTargetControls()
}
func detect() {
	steamRoots = windowsSteamRoots()
	detected = DiscoverInstallations(steamRoots)
	chooseTarget()
	if len(detected) == 0 {
		status("Steam-игры не найдены автоматически. Выберите папку игры кнопкой «Обзор» или вставьте путь вручную.")
	} else {
		status(fmt.Sprintf("Найдено установок: %d. Проверьте выбранный путь. Если библиотек несколько, пути доступны в списке.", len(detected)))
	}
}
func browse(id int) {
	display := make([]uint16, 32768)
	field := idPath
	label := "Выберите папку GarrysMod или Half-Life 2"
	if id == idBrowseNative {
		field, label = idNativePath, "Выберите папку мода abaddon_native"
		if selectedTarget() == TargetHL2Campaign {
			label = "Выберите папку для установки abaddon_campaign"
		}
	} else if selectedTarget() == TargetHL2Native {
		label = "Выберите папку Source SDK Base 2013 Singleplayer"
	}
	bi := browseInfo{Owner: mainWindow, DisplayName: &display[0], Title: wide(label), Flags: 0x0041}
	item, _, _ := shell32.NewProc("SHBrowseForFolderW").Call(uintptr(unsafe.Pointer(&bi)))
	if item == 0 {
		return
	}
	defer ole32.NewProc("CoTaskMemFree").Call(item)
	buf := make([]uint16, 32768)
	ok, _, _ := shell32.NewProc("SHGetPathFromIDListW").Call(item, uintptr(unsafe.Pointer(&buf[0])))
	if ok != 0 {
		setText(controls[field], syscall.UTF16ToString(buf))
		rememberTarget()
	}
}
func prefsDir() string {
	p := os.Getenv("LOCALAPPDATA")
	if p == "" {
		p, _ = os.UserConfigDir()
	}
	return filepath.Join(p, "AbaddonLauncher")
}
func loadPreferences() {
	prefs = defaultPreferences()
	if b, e := os.ReadFile(filepath.Join(prefsDir(), "settings.json")); e == nil {
		prefs = decodePreferences(b)
	}
}
func savePreferences() error {
	rememberTarget()
	if smokeUI {
		return nil
	}
	if e := os.MkdirAll(prefsDir(), 0700); e != nil {
		return e
	}
	b, err := json.MarshalIndent(prefs, "", "  ")
	if err != nil {
		return err
	}
	return writeAtomic(filepath.Join(prefsDir(), "settings.json"), b, "")
}
func setBusy(v bool) {
	busy = v
	enabled := uintptr(1)
	if v {
		enabled = 0
	}
	for id, h := range controls {
		if id != idStatus && id != idModeInfo {
			user32.NewProc("EnableWindow").Call(h, enabled)
		}
	}
	if !v {
		setTargetControls()
	}
}
func resolveInstallation() (Installation, error) {
	i, e := ValidateInstallation(strings.TrimSpace(textOf(controls[idPath])), selectedTarget())
	if e != nil {
		return i, e
	}
	for _, d := range detected {
		if strings.EqualFold(d.Root, i.Root) && d.Target == i.Target {
			i.SteamRoot = d.SteamRoot
			break
		}
	}
	if i.Target == TargetHL2Native || i.Target == TargetHL2Campaign {
		i.NativeRoot = strings.TrimSpace(textOf(controls[idNativePath]))
	}
	// A manually selected copy must not silently launch a different Steam copy.
	// Only a matching appmanifest discovered above can establish SteamRoot.
	return i, nil
}
func logResult(s string) {
	if smokeUI {
		return
	}
	_ = os.MkdirAll(prefsDir(), 0700)
	f, e := os.OpenFile(filepath.Join(prefsDir(), "launcher.log"), os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0600)
	if e == nil {
		defer f.Close()
		fmt.Fprintf(f, "%s %s\n", time.Now().Format(time.RFC3339), s)
	}
}
func action(id int) {
	if smokeUI {
		status("UI smoke: установка, откат и запуск игры отключены.")
		return
	}
	if busy {
		return
	}
	if id == idRelease {
		if selectedTarget() == TargetHL2Campaign && campaignUpdateRoot != "" {
			shell32.NewProc("ShellExecuteW").Call(mainWindow, uintptr(unsafe.Pointer(wide("open"))), uintptr(unsafe.Pointer(wide(campaignUpdateRoot))), 0, 0, 1)
		}
		return
	}
	source := bundleRoot
	if selectedTarget() == TargetHL2Campaign && campaignUpdateRoot != "" {
		source = campaignUpdateRoot
	}
	preferenceErr := savePreferences()
	i, e := resolveInstallation()
	if id == idDiagnostics {
		m, err := LoadManifest(source)
		msg := fmt.Sprintf("Цель: %s\nСборка: %s\nМатериалы: штатные Source; полноценный PBR отсутствует.\nГрафический клиент игры: здесь не проверен.", selectedTarget(), buildRevision)
		if e != nil {
			msg += "\nУстановка: " + e.Error()
		} else {
			msg += "\nУстановка подтверждена: " + i.Root
			if i.Target == TargetHL2Native {
				if modRoot, nativeErr := validateNativeLaunch(i); nativeErr != nil {
					msg += "\nFlight Lab: " + nativeErr.Error()
				} else {
					msg += "\nFlight Lab: модули Win32 и карта найдены в " + modRoot
				}
			}
			if i.Target == TargetHL2Campaign {
				msg += "\n" + describeCampaignBase(i)
				if baseErr := validateCampaignBase(i); baseErr != nil {
					msg += "\n" + baseErr.Error()
				}
				if dir, dirErr := campaignInstallPath(i); dirErr != nil {
					msg += "\n" + dirErr.Error()
				} else {
					msg += "\nПапка кампании: " + dir
					if modErr := validateCampaignMod(dir); modErr != nil {
						msg += "\n" + modErr.Error()
					}
					msg += "\nЖурнал движка с включённой консолью: " + filepath.Join(dir, "console.log")
				}
			}
		}
		if err != nil {
			msg += "\nПакет: " + err.Error()
		} else {
			msg += fmt.Sprintf("\nManifest: %s / %s; %d файлов.", m.Channel, m.Revision, len(m.Files))
		}
		if preferenceErr != nil {
			msg += "\nНастройки не сохранены: " + preferenceErr.Error()
		}
		msg += "\nДиагностика локальная; ничего не отправляется в сеть."
		status(msg)
		return
	}
	if e != nil {
		status("Папка игры не подтверждена: " + e.Error())
		return
	}
	if id == idOpen {
		folder := i.GameDir
		if i.Target == TargetHL2Campaign {
			folder = i.Root
			if dir, err := campaignInstallPath(i); err == nil {
				if info, err := os.Stat(dir); err == nil && info.IsDir() {
					folder = dir
				}
			}
		}
		shell32.NewProc("ShellExecuteW").Call(mainWindow, uintptr(unsafe.Pointer(wide("open"))), uintptr(unsafe.Pointer(wide(folder))), 0, 0, 1)
		return
	}
	if activeGame() {
		status("Закройте HL2 / Garry’s Mod перед установкой, откатом или запуском нового сеанса.")
		return
	}
	if id == idRollback {
		r, _, _ := messageBox.Call(mainWindow, uintptr(unsafe.Pointer(wide("Вернуть предыдущую установленную сборку? Текущая копия останется в резерве."))), uintptr(unsafe.Pointer(wide("Откат Abaddon"))), 0x00000004|0x00000020)
		if r != 6 {
			return
		}
	}
	var bspSource string
	if id == idGeoBSP {
		bspSource = chooseGeoBSP(i)
		if bspSource == "" {
			return
		}
	}
	o := selectedOptions()
	setBusy(true)
	if id == idGeoBSP {
		status("Создаю разрушаемую копию карты в папке мода…")
	} else if id == idUpdate {
		status("Проверка выпусков Abaddon на GitHub, включая бета-версии. Новая сборка будет установлена после проверки SHA-256.")
	} else {
		status("Проверка пакета и выбранной установки…")
	}
	go func() {
		var msg, updated string
		var err error
		switch id {
		case idGeoBSP:
			o.Map, msg, err = importGeoBSP(i, bspSource)
		case idUpdate:
			msg, updated, err = updateCampaign(updateClient(), i, filepath.Join(prefsDir(), "updates"), activeGame)
		case idInstall, idInstallRun:
			var dest string
			dest, err = InstallBundle(source, i)
			if err == nil {
				msg = "Установлено: " + dest
			}
		case idRollback:
			var dest string
			dest, err = RollbackInstallation(i)
			if err == nil {
				msg = "Восстановлено: " + dest
			}
		case idRun:
			msg = "Запуск установленной копии."
		}
		if err == nil && (id == idRun || id == idInstallRun || id == idGeoBSP) {
			var executable string
			var args []string
			executable, args, err = ConfigureLaunch(i, o)
			if err == nil {
				c := exec.Command(executable, args...)
				c.Dir = i.Root
				err = c.Start()
				if err == nil {
					_ = c.Process.Release()
					msg += "\nКоманда запуска передана клиенту. Состояние игры проверяйте в её окне."
				}
			}
		}
		if err != nil {
			msg = "Операция не завершена: " + err.Error()
		}
		if preferenceErr != nil {
			msg += "\nВыбор параметров не сохранён: " + preferenceErr.Error()
		}
		logResult(msg)
		resultMu.Lock()
		workResult, workUpdate = msg, updated
		resultMu.Unlock()
		user32.NewProc("PostMessageW").Call(mainWindow, wmFinished, 0, 0)
	}()
}

func wndProc(hwnd uintptr, msg uint32, w, l uintptr) uintptr {
	switch msg {
	case 0x0111: // WM_COMMAND
		id, event := int(w&0xffff), int((w>>16)&0xffff)
		if id == idTarget && event == 1 {
			rememberTarget()
			chooseTarget()
			return 0
		}
		if (id == idPath && (event == 1 || event == 5)) || (id == idNativePath && event == 0x0300) {
			refreshNativeAvailability()
		}
		if event == 0 {
			switch id {
			case idDetect:
				rememberTarget()
				detect()
			case idBrowse, idBrowseNative:
				browse(id)
				refreshNativeAvailability()
			case idInstallRun, idInstall, idRun, idRollback, idOpen, idDiagnostics, idUpdate, idRelease, idGeoBSP:
				action(id)
			}
		}
	case wmFinished:
		resultMu.Lock()
		s := workResult
		if workUpdate != "" {
			campaignUpdateRoot = workUpdate
		}
		resultMu.Unlock()
		setBusy(false)
		status(s)
		return 0
	case 0x0113: // WM_TIMER, CI smoke only
		if smokeUI {
			user32.NewProc("DestroyWindow").Call(hwnd)
			return 0
		}
	case 0x0010: // WM_CLOSE
		if busy {
			status("Дождитесь завершения операции.")
			return 0
		}
		if err := savePreferences(); err != nil {
			messageBox.Call(hwnd, uintptr(unsafe.Pointer(wide("Параметры лаунчера не сохранены: "+err.Error()))), uintptr(unsafe.Pointer(wide("Abaddon Launcher"))), 0x30)
		}
		user32.NewProc("DestroyWindow").Call(hwnd)
		return 0
	case 0x0002: // WM_DESTROY
		user32.NewProc("PostQuitMessage").Call(0)
		return 0
	}
	r, _, _ := user32.NewProc("DefWindowProcW").Call(hwnd, uintptr(msg), w, l)
	return r
}

func buildUI() error {
	user32.NewProc("SetProcessDPIAware").Call()
	dc, _, _ := user32.NewProc("GetDC").Call(0)
	dpi, _, _ := gdi32.NewProc("GetDeviceCaps").Call(dc, 88)
	user32.NewProc("ReleaseDC").Call(0, dc)
	if dpi > 0 {
		uiScale = float64(dpi) / 96
	}
	// Fit the complete compact form within the current work area at high DPI.
	var workArea struct{ Left, Top, Right, Bottom int32 }
	if ok, _, _ := user32.NewProc("SystemParametersInfoW").Call(0x0030, 0, uintptr(unsafe.Pointer(&workArea)), 0); ok != 0 {
		for _, fit := range []float64{float64(workArea.Right-workArea.Left-24) / 800, float64(workArea.Bottom-workArea.Top-24) / 650} {
			if fit > 0 && fit < uiScale {
				uiScale = fit
			}
		}
	}
	instance, _, _ = kernel32.NewProc("GetModuleHandleW").Call(0)
	cursor, _, _ := user32.NewProc("LoadCursorW").Call(0, 32512)
	icon, _, _ := user32.NewProc("LoadIconW").Call(0, 32512)
	wc := windowClass{WndProc: syscall.NewCallback(wndProc), Instance: instance, Cursor: cursor, Icon: icon, SmallIcon: icon, Background: 6, ClassName: wide("AbaddonLauncherWindow")}
	wc.Size = uint32(unsafe.Sizeof(wc))
	if r, _, e := user32.NewProc("RegisterClassExW").Call(uintptr(unsafe.Pointer(&wc))); r == 0 {
		return e
	}
	mainWindow, _, _ = createWindow.Call(0, uintptr(unsafe.Pointer(wc.ClassName)), uintptr(unsafe.Pointer(wide("Half-Life: Abaddon — Launcher"))), 0x00CA0000, 0x80000000, 0x80000000, scaled(800), scaled(650), 0, 0, instance, 0)
	if mainWindow == 0 {
		return fmt.Errorf("не удалось создать окно")
	}
	height := int32(-float64(15) * uiScale)
	font, _, _ = gdi32.NewProc("CreateFontW").Call(uintptr(height), 0, 0, 0, 400, 0, 0, 0, 1, 0, 0, 5, 0, uintptr(unsafe.Pointer(wide("Segoe UI"))))
	defer gdi32.NewProc("DeleteObject").Call(font)
	label("HALF-LIFE: ABADDON", 20, 16, 345, 26)
	label("Лаунчер · "+buildRevision, 20, 45, 345, 24)
	control("BUTTON", "Папка выпуска", idRelease, 380, 25, 165, 33, 0x00010000)
	control("BUTTON", "Обновить из GitHub", idUpdate, 555, 25, 205, 33, 0x00010000)
	label("Клиент", 20, 84, 120, 24)
	combo(idTarget, 145, 80, 425, []string{"Garry’s Mod — игровая сборка", "Half-Life 2 — карты и модели", "HL2 · Кампания и Flight Lab (SDK)", "Кампания HL2 — локальный hl2.exe"}, false)
	control("BUTTON", "Найти игры", idDetect, 585, 79, 175, 29, 0x00010000)
	control("STATIC", "", idModeInfo, 20, 116, 740, 34, 0)
	label("Папка игры", 20, 160, 120, 24)
	combo(idPath, 145, 156, 485, nil, true)
	control("BUTTON", "Обзор…", idBrowse, 640, 155, 120, 29, 0x00010000)
	label("Старт", 20, 203, 120, 24)
	combo(idMap, 145, 199, 615, nil, false)
	label("Графика", 20, 246, 120, 24)
	combo(idGraphics, 145, 242, 615, []string{"Настройки игры — не менять", "Сбалансированный — тени 1024, фильтрация 8×", "Высокий — тени 2048, фильтрация 16×"}, false)
	control("STATIC", "Материалы: штатные Source. PBR отсутствует. Профиль не добавляет недостающие тени или отражения.", idMaterial, 20, 278, 740, 40, 0)
	control("STATIC", "Папка мода", idNativeLabel, 20, 282, 120, 24, 0)
	control("EDIT", "", idNativePath, 145, 277, 485, 29, 0x00810080)
	control("BUTTON", "Обзор…", idBrowseNative, 640, 276, 120, 29, 0x00010000)
	label("Разрешение", 20, 326, 120, 24)
	combo(idResolution, 145, 322, 250, []string{"Из настроек игры", "1280 × 720", "1920 × 1080", "2560 × 1440"}, false)
	control("BUTTON", "В окне", idWindowed, 420, 321, 145, 29, 0x00010003)
	control("BUTTON", "Консоль", idConsole, 590, 321, 165, 29, 0x00010003)
	control("BUTTON", "Установить и запустить", idInstallRun, 20, 370, 285, 36, 0x00010001)
	control("BUTTON", "Только установить", idInstall, 318, 370, 215, 36, 0x00010000)
	control("BUTTON", "Запустить", idRun, 546, 370, 214, 36, 0x00010000)
	control("BUTTON", "Откатить установку", idRollback, 20, 417, 208, 32, 0x00010000)
	control("BUTTON", "Папка игры", idOpen, 238, 417, 148, 32, 0x00010000)
	control("BUTTON", "Диагностика", idDiagnostics, 396, 417, 152, 32, 0x00010000)
	control("BUTTON", "BSP → GeoMod и запуск", idGeoBSP, 558, 417, 202, 32, 0x00010000)
	control("EDIT", "", idStatus, 20, 465, 740, 130, 0x00800000|0x00200000|0x00000804|0x00000040)
	switch prefs.Target {
	case TargetHL2:
		setChoice(idTarget, 1)
	case TargetHL2Native:
		setChoice(idTarget, 2)
	case TargetHL2Campaign:
		setChoice(idTarget, 3)
	}
	detect()
	if smokeUI {
		for _, id := range []int{idTarget, idPath, idNativePath, idBrowseNative, idMap, idGraphics, idResolution, idStatus, idInstallRun, idRollback, idUpdate, idRelease} {
			if controls[id] == 0 {
				return fmt.Errorf("missing control %d", id)
			}
		}
		for index, target := range []Target{TargetGMod, TargetHL2, TargetHL2Native, TargetHL2Campaign} {
			setChoice(idTarget, index)
			chooseTarget()
			if selectedTarget() != target || choice(idGraphics) < 0 || choice(idMap) < 0 {
				return fmt.Errorf("invalid profile controls for %s", target)
			}
		}
		setChoice(idTarget, 0)
		chooseTarget()
		for _, id := range []int{idInstallRun, idInstall, idRun, idRollback, idOpen} {
			user32.NewProc("EnableWindow").Call(controls[id], 0)
		}
		user32.NewProc("SetTimer").Call(mainWindow, 1, 300, 0)
	}
	user32.NewProc("ShowWindow").Call(mainWindow, 1)
	user32.NewProc("UpdateWindow").Call(mainWindow)
	var m winMessage
	for {
		r, _, e := user32.NewProc("GetMessageW").Call(uintptr(unsafe.Pointer(&m)), 0, 0, 0)
		if int32(r) == -1 {
			return e
		}
		if r == 0 {
			break
		}
		// Native dialog navigation gives tab, arrows and access to every control.
		handled, _, _ := user32.NewProc("IsDialogMessageW").Call(mainWindow, uintptr(unsafe.Pointer(&m)))
		if handled == 0 {
			user32.NewProc("TranslateMessage").Call(uintptr(unsafe.Pointer(&m)))
			user32.NewProc("DispatchMessageW").Call(uintptr(unsafe.Pointer(&m)))
		}
	}
	return nil
}

func registryString(hive uintptr, subkey, name string, view uintptr) string {
	var key uintptr
	r, _, _ := advapi32.NewProc("RegOpenKeyExW").Call(hive, uintptr(unsafe.Pointer(wide(subkey))), 0, 0x20019|view, uintptr(unsafe.Pointer(&key)))
	if r != 0 {
		return ""
	}
	defer advapi32.NewProc("RegCloseKey").Call(key)
	var typ, size uint32
	r, _, _ = advapi32.NewProc("RegQueryValueExW").Call(key, uintptr(unsafe.Pointer(wide(name))), 0, uintptr(unsafe.Pointer(&typ)), 0, uintptr(unsafe.Pointer(&size)))
	if r != 0 || size == 0 || size > 65536 || (typ != 1 && typ != 2) {
		return ""
	}
	b := make([]uint16, size/2+1)
	r, _, _ = advapi32.NewProc("RegQueryValueExW").Call(key, uintptr(unsafe.Pointer(wide(name))), 0, uintptr(unsafe.Pointer(&typ)), uintptr(unsafe.Pointer(&b[0])), uintptr(unsafe.Pointer(&size)))
	if r != 0 {
		return ""
	}
	return syscall.UTF16ToString(b)
}
func windowsSteamRoots() []string {
	var paths []string
	paths = append(paths, registryString(0x80000001, `Software\Valve\Steam`, "SteamPath", 0))
	for _, view := range []uintptr{0x0200, 0x0100} {
		paths = append(paths, registryString(0x80000002, `SOFTWARE\Valve\Steam`, "InstallPath", view))
	}
	for _, env := range []string{"ProgramFiles(x86)", "ProgramFiles"} {
		if p := os.Getenv(env); p != "" {
			paths = append(paths, filepath.Join(p, "Steam"))
		}
	}
	seen := map[string]bool{}
	var result []string
	for _, p := range paths {
		if p != "" && !seen[strings.ToLower(p)] {
			seen[strings.ToLower(p)] = true
			result = append(result, p)
		}
	}
	return result
}

type processEntry struct {
	Size, Usage, ProcessID             uint32
	DefaultHeapID                      uintptr
	ModuleID, Threads, ParentProcessID uint32
	Priority                           int32
	Flags                              uint32
	Exe                                [260]uint16
}

func activeGame() bool {
	h, _, _ := kernel32.NewProc("CreateToolhelp32Snapshot").Call(2, 0)
	if h == ^uintptr(0) {
		return false
	}
	defer kernel32.NewProc("CloseHandle").Call(h)
	p := processEntry{}
	p.Size = uint32(unsafe.Sizeof(p))
	r, _, _ := kernel32.NewProc("Process32FirstW").Call(h, uintptr(unsafe.Pointer(&p)))
	for r != 0 {
		name := strings.ToLower(syscall.UTF16ToString(p.Exe[:]))
		if name == "gmod.exe" || name == "hl2.exe" || name == "garrysmod.exe" {
			return true
		}
		r, _, _ = kernel32.NewProc("Process32NextW").Call(h, uintptr(unsafe.Pointer(&p)))
	}
	return false
}

func main() {
	runtime.LockOSThread()
	_, _, _ = ole32.NewProc("CoInitializeEx").Call(0, 2)
	defer ole32.NewProc("CoUninitialize").Call()
	executable, e := os.Executable()
	if e != nil {
		os.Exit(1)
	}
	bundleRoot = filepath.Dir(executable)
	campaignProfile := false
	for index, arg := range os.Args[1:] {
		if arg == "--smoke-ui" {
			smokeUI = true
		}
		if arg == "--profile" && index+2 < len(os.Args) && os.Args[index+2] == "campaign" {
			campaignProfile = true
		}
	}
	if !smokeUI {
		mutex, _, err := kernel32.NewProc("CreateMutexW").Call(0, 0, uintptr(unsafe.Pointer(wide(`Local\AbaddonLauncher_v1`))))
		if mutex == 0 {
			messageBox.Call(0, uintptr(unsafe.Pointer(wide("Не удалось создать блокировку лаунчера."))), uintptr(unsafe.Pointer(wide("Abaddon Launcher"))), 0x10)
			os.Exit(1)
		}
		defer kernel32.NewProc("CloseHandle").Call(mutex)
		if err == syscall.Errno(183) {
			messageBox.Call(0, uintptr(unsafe.Pointer(wide("Лаунчер уже открыт. Используйте существующее окно."))), uintptr(unsafe.Pointer(wide("Abaddon Launcher"))), 0x40)
			return
		}
	}
	if smokeUI {
		p, e := os.MkdirTemp("", "abaddon-ui-smoke-")
		if e != nil {
			os.Exit(2)
		}
		defer os.RemoveAll(p)
		_ = os.Setenv("LOCALAPPDATA", p)
	}
	if m, err := LoadManifest(bundleRoot); err == nil {
		buildRevision = m.Revision[:12]
		campaignProfile = campaignProfile || campaignPackage(m)
	}
	loadPreferences()
	if campaignProfile {
		prefs.Target = TargetHL2Campaign
	}
	if e = buildUI(); e != nil {
		logResult(e.Error())
		if !smokeUI {
			messageBox.Call(0, uintptr(unsafe.Pointer(wide(e.Error()))), uintptr(unsafe.Pointer(wide("Abaddon Launcher"))), 0x10)
		}
		os.Exit(1)
	}
}
