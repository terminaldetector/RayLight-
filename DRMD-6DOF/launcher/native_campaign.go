package main

import (
	"bufio"
	"crypto/sha256"
	"debug/pe"
	"encoding/binary"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
)

const (
	campaignDirectory = "abaddon_campaign"
	campaignProject   = "raylight-abaddon-hl2-campaign"
	campaignFirstMap  = "d1_trainstation_01"
)

// Offer these starts in the campaign launcher. Append the options
// after the original routes so saved launch indices keep their meaning.
type episodeStart struct {
	mapChoice
	directory, pack string
}

var episodeStarts = []episodeStart{
	{mapChoice{"ep1_citadel_00", "Episode One — Чрезвычайная тревога"}, "episodic", "ep1_pak"},
	{mapChoice{"ep2_outland_01", "Episode Two — В Белую Рощу"}, "ep2", "ep2_pak"},
}

func campaignEpisode(name string) *episodeStart {
	for i := range episodeStarts {
		if episodeStarts[i].name == name {
			return &episodeStarts[i]
		}
	}
	return nil
}

// An episode's VPK can contain just textures and sounds. Look for its
// starting BSP in the v1/v2 directory tree without reading payload chunks.
func packedEpisodeMap(path, name string) bool {
	if regularFile(path) != nil {
		return false
	}
	f, err := os.Open(path)
	if err != nil {
		return false
	}
	defer f.Close()
	var header [3]uint32 // signature, version, directory size
	if binary.Read(f, binary.LittleEndian, &header) != nil || header[0] != 0x55aa1234 || header[2] > 64<<20 {
		return false
	}
	switch header[1] {
	case 1:
	case 2:
		if _, err := f.Seek(16, io.SeekCurrent); err != nil {
			return false
		}
	default:
		return false
	}
	tree := bufio.NewReader(io.LimitReader(f, int64(header[2])))
	for {
		ext, err := tree.ReadSlice(0)
		if err != nil || len(ext) == 1 {
			return false
		}
		bsp := strings.EqualFold(string(ext), "bsp\x00")
		for {
			directory, err := tree.ReadSlice(0)
			if err != nil {
				return false
			}
			if len(directory) == 1 {
				break
			}
			maps := bsp && strings.EqualFold(string(directory), "maps\x00")
			for {
				file, err := tree.ReadSlice(0)
				if err != nil {
					return false
				}
				if len(file) == 1 {
					break
				}
				match := maps && strings.EqualFold(string(file), name+"\x00")
				var entry [18]byte
				if _, err := io.ReadFull(tree, entry[:]); err != nil || binary.LittleEndian.Uint16(entry[16:]) != 0xffff {
					return false
				}
				preload := int(binary.LittleEndian.Uint16(entry[4:]))
				if _, err := tree.Discard(preload); err != nil {
					return false
				}
				if match {
					return true
				}
			}
		}
	}
}

func (episode *episodeStart) validate(inst Installation, mod string) error {
	if !nativeSourceModule(filepath.Join(mod, "bin", "server.dll"), "npc_hunter") ||
		!nativeSourceModule(filepath.Join(mod, "bin", "client.dll"), episode.name) {
		return errors.New("Установите обновление кампании с поддержкой Episode One и Episode Two через «Обновить из GitHub».")
	}
	root := filepath.Join(inst.Root, episode.directory)
	if regularFile(filepath.Join(root, "maps", episode.name+".bsp")) == nil {
		return nil
	}
	for _, suffix := range []string{"_dir.vpk", ".vpk"} {
		if packedEpisodeMap(filepath.Join(root, episode.pack+suffix), episode.name) {
			return nil
		}
	}
	return fmt.Errorf("%s. Карта %s.bsp не найдена в папке %s или в архиве %s. Установите эпизод в той же библиотеке Steam, что и Half-Life 2, и проверьте файлы игры.", episode.label, episode.name, root, episode.pack)
}

func campaignPackage(m BuildManifest) bool {
	return m.Project == campaignProject && m.PayloadRoot == campaignDirectory
}

func campaignInstallPath(inst Installation) (string, error) {
	dir := strings.TrimSpace(inst.NativeRoot)
	if dir == "" {
		return filepath.Join(inst.Root, campaignDirectory), nil
	}
	if len(dir) >= 2 && dir[0] == '"' && dir[len(dir)-1] == '"' {
		dir = dir[1 : len(dir)-1]
	}
	dir, err := filepath.Abs(dir)
	if err != nil {
		return "", err
	}
	if !strings.EqualFold(filepath.Base(dir), campaignDirectory) {
		dir = filepath.Join(dir, campaignDirectory)
	}
	relative, err := filepath.Rel(strings.ToLower(inst.Root), strings.ToLower(dir))
	if err == nil && relative != ".." && !strings.HasPrefix(relative, ".."+string(filepath.Separator)) &&
		relative != campaignDirectory {
		return "", errors.New("Используйте папку abaddon_campaign рядом с hl2.exe либо отдельную папку вне установки игры")
	}
	if err := noLinks(dir, true); err != nil {
		return "", err
	}
	return dir, nil
}

func campaignWin32(filename string, isDLL bool) error {
	if err := regularFile(filename); err != nil {
		return err
	}
	binary, err := pe.Open(filename)
	if err != nil {
		return fmt.Errorf("%s: файл PE не распознан: %w", filename, err)
	}
	defer binary.Close()
	_, isPE32 := binary.OptionalHeader.(*pe.OptionalHeader32)
	if !isPE32 || binary.Machine != pe.IMAGE_FILE_MACHINE_I386 ||
		(binary.Characteristics&pe.IMAGE_FILE_DLL != 0) != isDLL {
		return fmt.Errorf("%s: требуется Win32/i386, обнаружена архитектура PE 0x%04x", filename, binary.Machine)
	}
	return nil
}

func validateCampaignBase(inst Installation) error {
	if err := campaignWin32(inst.Executable, false); err != nil {
		return fmt.Errorf("Клиент HL2: %w", err)
	}
	if err := campaignWin32(filepath.Join(inst.Root, "bin", "engine.dll"), true); err != nil {
		return fmt.Errorf("Движок HL2: %w", err)
	}
	return nil
}

func validateCampaignMod(mod string) error {
	pairs, err := readVDF(filepath.Join(mod, "gameinfo.txt"))
	if err != nil {
		return fmt.Errorf("Кампания HL2: %w", err)
	}
	info, _ := vdfFind(pairs, "GameInfo")
	filesystem, _ := vdfFind(info.children, "FileSystem")
	appID, _ := vdfFind(filesystem.children, "SteamAppId")
	if appID.value != "220" {
		return errors.New("Кампания HL2: gameinfo.txt должен указывать SteamAppId 220")
	}
	for _, module := range []struct{ file, marker string }{
		{"client.dll", "m_bAbaddonFlight"},
		{"server.dll", "abaddon_flight"},
	} {
		if !nativeSourceModule(filepath.Join(mod, "bin", module.file), module.marker) {
			return fmt.Errorf("Кампания HL2: нужна библиотека Abaddon Win32 bin/%s", module.file)
		}
	}
	for _, path := range []string{
		"cfg/abaddon_campaign_controls.cfg",
		"scripts/abaddon_hudlayout.res",
		"resource/abaddon_native_english.txt",
		"resource/abaddon_native_russian.txt",
	} {
		if err := regularFile(filepath.Join(mod, filepath.FromSlash(path))); err != nil {
			return fmt.Errorf("Кампания HL2: не найден ресурс %s: %w", path, err)
		}
	}
	return nil
}

func describeCampaignBase(inst Installation) string {
	var report []string
	for _, path := range []string{filepath.Join(inst.GameDir, "steam.inf"), filepath.Join(inst.Root, "steam.inf")} {
		if raw, err := os.ReadFile(path); err == nil {
			for _, line := range strings.Split(string(raw), "\n") {
				if key, value, ok := strings.Cut(line, "="); ok && strings.EqualFold(strings.TrimSpace(key), "PatchVersion") {
					report = append(report, "PatchVersion "+strings.TrimSpace(value))
				}
			}
			break
		}
	}
	engine := filepath.Join(inst.Root, "bin", "engine.dll")
	for _, path := range []string{inst.Executable, engine} {
		line := path
		if err := regularFile(path); err != nil {
			report = append(report, line+" · "+err.Error())
			continue
		}
		binary, err := pe.Open(path)
		if err == nil {
			line += fmt.Sprintf(" · PE 0x%04x · stamp %08x", binary.Machine, binary.TimeDateStamp)
			if path == engine {
				for _, version := range []string{"VClient017", "ServerGameDLL009"} {
					found := false
					for _, section := range binary.Sections {
						if section.Name == ".rdata" || section.Name == ".data" {
							found = containsModuleMarker(section.Open(), []byte(version+"\x00"))
							if found {
								break
							}
						}
					}
					status := "отсутствует в таблице строк"
					if found {
						status = "найдена в таблице строк"
					}
					line += "\n" + version + " · строка " + status
				}
			}
			binary.Close()
		}
		if file, err := os.Open(path); err == nil {
			hash := sha256.New()
			_, err = io.Copy(hash, file)
			file.Close()
			if err == nil {
				line += "\nSHA-256 " + hex.EncodeToString(hash.Sum(nil))
			}
		}
		report = append(report, line)
	}
	return strings.Join(report, "\n")
}

func restoreCampaignProgress(current, stage string) error {
	// Roll back the shipped controls with the rest of the build while carrying
	// the pilot's latest saves, key bindings and custom cfg scripts forward.
	controls := filepath.Join(stage, "cfg", "abaddon_campaign_controls.cfg")
	defaults, err := os.ReadFile(controls)
	if err != nil && !os.IsNotExist(err) {
		return err
	}
	for _, relative := range []string{"save", "cfg"} {
		source := filepath.Join(current, relative)
		if _, err := os.Lstat(source); os.IsNotExist(err) {
			continue
		} else if err != nil {
			return err
		}
		target := filepath.Join(stage, relative)
		if err := os.RemoveAll(target); err != nil {
			return err
		}
		if err := copyTree(source, target); err != nil {
			return err
		}
	}
	if defaults != nil {
		return os.WriteFile(controls, defaults, 0644)
	}
	return nil
}
