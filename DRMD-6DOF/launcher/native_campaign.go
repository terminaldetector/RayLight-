package main

import (
	"crypto/sha256"
	"debug/pe"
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
