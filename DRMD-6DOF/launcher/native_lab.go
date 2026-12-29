package main

import (
	"abaddon/launcher/geomodbsp"
	"bytes"
	"debug/pe"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
)

const (
	nativeLabMap = "d6_native_flightlab"
	hopperMap    = "gm_flatgrass"
	spiderMap    = "gm_construct"
)

type mapChoice struct {
	name  string
	label string
}

// Keep existing map indices stable in saved launcher profiles.
var chapterStarts = []mapChoice{
	{campaignFirstMap, "Кампания — Прибытие"},
	{"d1_trainstation_05", "Кампания HL2 — Великий день"},
	{"d1_canals_01", "Кампания HL2 — Через каналы"},
	{"d1_canals_06", "Кампания HL2 — Водная преграда"},
	{"d1_eli_01", "Кампания HL2 — Восточная Чёрная Меза"},
	{"d1_town_01", "Кампания HL2 — Рейвенхольм"},
	{"d2_coast_01", "Кампания HL2 — Шоссе 17"},
	{"d2_coast_09", "Кампания HL2 — Песчаные ловушки"},
	{"d2_prison_01", "Кампания HL2 — Нова Проспект"},
	{"d2_prison_06", "Кампания HL2 — Запутанность"},
	{"d3_c17_01", "Кампания HL2 — Нарушитель номер один"},
	{"d3_c17_09", "Кампания HL2 — За Фрименом!"},
	{"d3_citadel_01", "Кампания HL2 — Наши благодетели"},
	{"d3_breen_01", "Кампания HL2 — Тёмная энергия"},
}

func isCampaignStart(name string) bool {
	for _, chapter := range chapterStarts {
		if chapter.name == name {
			return true
		}
	}
	return false
}

func targetMaps(target Target) []mapChoice {
	geo := []mapChoice{
		{"d6_geo_world", "GeoMod — Экспедиция"},
		{"d6_geo_depths", "GeoMod — Глубинная шахта"},
		{"d6_geo_orbit", "GeoMod — Орбитальная станция"},
		{"d6_geo_vault", "GeoMod — Relay Vault"},
		{"d6_geo_reactor", "GeoMod — Reactor Escape"},
		{"d6_geomod", "GeoMod — Полигон разрушений"},
		{"d6_geo_bsp_city17_drain", "BSP • City 17 — канал"},
		{"d6_geo_bsp_relay_vault", "BSP • Relay Vault — весь уровень"},
		{"d6_geo_bsp_reactor_escape", "BSP • Reactor Escape — весь уровень"},
		{"d6_geo_bsp_rogue_reactor", "BSP • Реактор — весь уровень"},
		{"d6_geo_bsp_native_flightlab", "BSP • Flight Lab — весь уровень"},
	}
	if target == TargetHL2Campaign {
		starts := []mapChoice{
			chapterStarts[0],
			{"", "Меню кампании / сохранения"},
			{"d6_rogue_reactor", "Дополнительная миссия — Реактор"},
			{"d6_reactor_escape", "Боевая арена — Рой, Enforcer и Arc"},
		}
		starts = append(starts, chapterStarts[1:]...)
		for _, episode := range episodeStarts {
			starts = append(starts, episode.mapChoice)
		}
		return append(starts, geo...)
	}
	if target == TargetHL2Native {
		return append(append([]mapChoice{{"", "Меню игры"}, {nativeLabMap, "Полигон — Native Flight Lab"}}, chapterStarts...), geo...)
	}
	maps := []mapChoice{
		{"", "Меню игры"},
		{"d6_city17_drain", "Эпизод — City 17"},
		{"d6_reactor_escape", "Реактор — Escape"},
		{"d6_relay_vault", "Арена — Relay Vault"},
	}
	if target == TargetGMod {
		maps = append(maps,
			mapChoice{"d6_rogue_reactor", "Roguelike — Reactor"},
			mapChoice{hopperMap, "Hopper V1 — gm_flatgrass (Sandbox)"},
			mapChoice{spiderMap, "Паук-турель — gm_construct"},
		)
		maps = append(maps, chapterStarts...)
		maps = append(maps, geo...)
	}
	return maps
}

func targetAllowsMap(target Target, name string) bool {
	if (target == TargetGMod || target == TargetHL2Campaign || target == TargetHL2Native) && geomodbsp.IsMap(name) {
		return true
	}
	for _, choice := range targetMaps(target) {
		if choice.name == name {
			return true
		}
	}
	return false
}

func discoverNativeRoot(inst Installation) string {
	localSteamApps := filepath.Dir(filepath.Dir(inst.Root))
	roots := []string{localSteamApps}
	if inst.SteamRoot != "" {
		roots = append([]string{filepath.Join(inst.SteamRoot, "steamapps")}, roots...)
	}
	for _, steamApps := range roots {
		candidate := filepath.Join(steamApps, "sourcemods", "abaddon_native")
		if regularFile(filepath.Join(candidate, "gameinfo.txt")) == nil {
			return candidate
		}
	}
	return ""
}

func nativeSourceModule(path, marker string) bool {
	if regularFile(path) != nil {
		return false
	}
	dll, err := pe.Open(path)
	if err != nil {
		return false
	}
	defer dll.Close()
	_, pe32 := dll.OptionalHeader.(*pe.OptionalHeader32)
	if !pe32 || dll.Machine != pe.IMAGE_FILE_MACHINE_I386 || dll.Characteristics&pe.IMAGE_FILE_DLL == 0 {
		return false
	}
	for _, name := range []string{".rdata", ".data", ".text"} {
		if section := dll.Section(name); section != nil && containsModuleMarker(section.Open(), []byte(marker+"\x00")) {
			return true
		}
	}
	return false
}

func containsModuleMarker(reader io.Reader, literal []byte) bool {
	buffer := make([]byte, 32<<10)
	offset := 0
	for {
		n, err := reader.Read(buffer[offset:])
		end := offset + n
		if bytes.Contains(buffer[:end], literal) {
			return true
		}
		if err != nil || n == 0 {
			return false
		}
		offset = min(end, len(literal)-1)
		copy(buffer, buffer[end-offset:end])
	}
}

// Source SDK 2013 splits -insert_search_path on commas. Put our mod
// first so retail content cannot override the Abaddon scripts.
func campaignSearchPath(inst Installation, mod, name string) (string, error) {
	if inst.Target == TargetGMod {
		if err := regularFile(filepath.Join(mod, "lua", "autorun", "d6_hl2_campaign.lua")); err != nil {
			return "", errors.New("Обновите аддон Abaddon для кампании Half-Life 2.")
		}
		// Garry's Mod mounts Steam content itself, including other libraries.
		return "", nil
	}
	if !nativeSourceModule(filepath.Join(mod, "bin", "server.dll"), "d6_campaign_enabled") {
		return "", errors.New("Обновите мод abaddon_native до версии с кампанией Half-Life 2.")
	}

	for _, dir := range []string{mod, inst.GameDir} {
		if regularFile(filepath.Join(dir, "maps", name+".bsp")) == nil {
			return "", nil
		}
	}
	if inst.Target == TargetHL2Campaign {
		return "", fmt.Errorf("Карта %s отсутствует в %s. Проверьте путь к игре и файлы Half-Life 2.", name, inst.GameDir)
	}
	for _, game := range DiscoverInstallations([]string{inst.SteamRoot}) {
		if game.Target != TargetHL2 || regularFile(filepath.Join(game.GameDir, "maps", name+".bsp")) != nil {
			continue
		}
		if strings.Contains(mod+game.GameDir, ",") {
			return "", errors.New("Для подключения карт Half-Life 2 движку нужны пути без запятых.")
		}
		return mod + "," + game.GameDir, nil
	}
	return "", fmt.Errorf("Карта %s отсутствует. Установите Half-Life 2 в Steam и проверьте файлы игры.", name)
}

func validateNativeLaunch(inst Installation) (string, error) {
	sdkRegistered := false
	if inst.SteamRoot != "" && regularFile(filepath.Join(inst.SteamRoot, "steam.exe")) == nil {
		for _, detected := range DiscoverInstallations([]string{inst.SteamRoot}) {
			if detected.Target == TargetHL2Native && strings.EqualFold(detected.Root, inst.Root) {
				sdkRegistered = true
				break
			}
		}
	}
	if !sdkRegistered {
		return "", errors.New("Steam не подтвердил выбранную установку Source SDK Base 2013 Singleplayer (243730).")
	}
	mod := strings.TrimSpace(inst.NativeRoot)
	if mod == "" {
		mod = discoverNativeRoot(inst)
	}
	if mod == "" {
		return "", errors.New("Укажите папку экспериментального мода abaddon_native.")
	}
	mod, err := filepath.Abs(mod)
	if err != nil {
		return "", err
	}
	pairs, err := readVDF(filepath.Join(mod, "gameinfo.txt"))
	if err != nil {
		return "", fmt.Errorf("Не найден gameinfo.txt Flight Lab: %w", err)
	}
	info, _ := vdfFind(pairs, "GameInfo")
	filesystem, _ := vdfFind(info.children, "FileSystem")
	appID, _ := vdfFind(filesystem.children, "SteamAppId")
	if appID.value != "243730" {
		return "", errors.New("gameinfo.txt Flight Lab должен указывать SteamAppId 243730.")
	}
	for _, dll := range []struct{ name, marker string }{
		{"client.dll", "m_bAbaddonFlight"},
		{"server.dll", "abaddon_flight"},
	} {
		if !nativeSourceModule(filepath.Join(mod, "bin", dll.name), dll.marker) {
			return "", fmt.Errorf("Нужна библиотека Win32 Flight Lab: bin/%s.", dll.name)
		}
	}
	mapPath := filepath.Join(mod, "maps", nativeLabMap+".bsp")
	if regularFile(mapPath) != nil {
		return "", fmt.Errorf("В Flight Lab отсутствует maps/%s.bsp.", nativeLabMap)
	}
	f, err := os.Open(mapPath)
	if err != nil {
		return "", err
	}
	defer f.Close()
	var header [4 + 4 + 64*16 + 4]byte
	if _, err := io.ReadFull(f, header[:]); err != nil || string(header[:4]) != "VBSP" || binary.LittleEndian.Uint32(header[4:8]) != 20 {
		return "", fmt.Errorf("Карта %s не распознана как Source BSP версии 20.", nativeLabMap)
	}
	return mod, nil
}
