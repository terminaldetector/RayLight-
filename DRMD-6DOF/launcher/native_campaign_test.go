package main

import (
	"debug/pe"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

func campaignTestBundle(t *testing.T, revision string) string {
	t.Helper()
	temporary := t.TempDir()
	modules := filepath.Join(temporary, "modules")
	client := filepath.Join(modules, "client.dll")
	server := filepath.Join(modules, "server.dll")
	nativeTestDLL(t, client, pe.IMAGE_FILE_MACHINE_I386, "m_bAbaddonFlight")
	nativeTestDLL(t, server, pe.IMAGE_FILE_MACHINE_I386, "abaddon_flight\x00d6_campaign_enabled")
	bundle := filepath.Join(temporary, "bundle")
	m := bundleAt(t, bundle, revision, map[string]string{
		"bin/client.dll": get(t, client), "bin/server.dll": get(t, server),
		"gameinfo.txt":                        `"GameInfo" { "FileSystem" { "SteamAppId" "220" } }`,
		"scripts/abaddon_hudlayout.res":       "HUD " + revision,
		"resource/abaddon_native_english.txt": "English",
		"resource/abaddon_native_russian.txt": "Russian",
		"cfg/abaddon_campaign_controls.cfg":   "test binds",
		"maps/d6_reactor_escape.bsp":          "test encounter map",
		"maps/d6_rogue_reactor.bsp":           "test optional map",
	})
	if err := os.Rename(filepath.Join(bundle, filepath.FromSlash(m.PayloadRoot)), filepath.Join(bundle, campaignDirectory)); err != nil {
		t.Fatal(err)
	}
	m.Project, m.PayloadRoot = campaignProject, campaignDirectory
	writeManifest(t, bundle, m)
	return bundle
}

func TestCampaignInstallsElsewhereAndUsesSelectedEXE(t *testing.T) {
	fixture := t.TempDir()
	inst := gameAt(t, filepath.Join(fixture, "Игры Space", "HL2"), TargetHL2Campaign)
	nativeTestPE(t, inst.Executable, pe.IMAGE_FILE_MACHINE_I386, pe.IMAGE_FILE_EXECUTABLE_IMAGE, "")
	engine := filepath.Join(inst.Root, "bin", "engine.dll")
	nativeTestDLL(t, engine, pe.IMAGE_FILE_MACHINE_I386, "engine")
	inst.SteamRoot = filepath.Join(fixture, "Steam")
	put(t, filepath.Join(inst.SteamRoot, "steam.exe"), "Steam fixture")

	inst.NativeRoot = filepath.Join(fixture, "Моды Source")
	destination := filepath.Join(inst.NativeRoot, campaignDirectory)
	stockGameInfo := get(t, filepath.Join(inst.GameDir, "gameinfo.txt"))
	existingEXE := get(t, inst.Executable)
	got, err := InstallBundle(campaignTestBundle(t, "a"), inst)
	if err != nil || got != destination {
		t.Fatalf("campaign install %q: %v", got, err)
	}
	savedGame := filepath.Join(destination, "save", "autosave.sav")
	put(t, savedGame, "manual save")
	got, err = InstallBundle(campaignTestBundle(t, "b"), inst)
	if err != nil || got != destination {
		t.Fatalf("campaign upgrade %q: %v", got, err)
	}
	hud := filepath.Join(destination, "scripts", "abaddon_hudlayout.res")
	if get(t, hud) != "HUD b" || get(t, savedGame) != "manual save" {
		t.Fatal("campaign update lost its payload or existing saves")
	}
	put(t, savedGame, "progress after update")
	got, err = RollbackInstallation(inst)
	if err != nil || got != destination || get(t, hud) != "HUD a" || get(t, savedGame) != "progress after update" {
		t.Fatalf("campaign rollback %q: %v", got, err)
	}

	if _, _, err := ConfigureLaunch(inst, LaunchOptions{Map: campaignFirstMap}); err == nil {
		t.Fatal("absent campaign map was accepted")
	}
	put(t, filepath.Join(inst.GameDir, "maps", campaignFirstMap+".bsp"), "test opening")
	executable, args, err := ConfigureLaunch(inst, LaunchOptions{Map: campaignFirstMap, Console: true})
	wantArgs := []string{"-game", destination, "-novid", "-fullscreen", "-console", "-condebug", "+exec", "abaddon_campaign_controls.cfg", "+map", campaignFirstMap}
	if err != nil || executable != inst.Executable || !reflect.DeepEqual(args, wantArgs) {
		t.Fatalf("wrong direct launch: %q %q (%v)", executable, args, err)
	}
	put(t, filepath.Join(destination, "cfg", "config.cfg"), "custom binds")
	if _, args, err := ConfigureLaunch(inst, LaunchOptions{Map: "d6_reactor_escape"}); err != nil || len(args) == 0 || args[len(args)-1] != "d6_reactor_escape" || strings.Contains(strings.Join(args, " "), "+exec") {
		t.Fatalf("encounter launch or existing bindings: %q (%v)", args, err)
	}
	if _, args, err := ConfigureLaunch(inst, LaunchOptions{Map: "d6_rogue_reactor"}); err != nil || len(args) == 0 || args[len(args)-1] != "d6_rogue_reactor" {
		t.Fatalf("optional mission launch: %q (%v)", args, err)
	}
	if get(t, filepath.Join(inst.GameDir, "gameinfo.txt")) != stockGameInfo || get(t, inst.Executable) != existingEXE {
		t.Fatal("campaign installer wrote to stock HL2 files")
	}
	if _, err := os.Stat(filepath.Join(inst.Root, campaignDirectory)); !os.IsNotExist(err) {
		t.Fatalf("campaign unexpectedly installed beside HL2: %v", err)
	}
	if report := describeCampaignBase(inst); !strings.Contains(report, "PE 0x014c") || !strings.Contains(report, "SHA-256") {
		t.Fatalf("missing build diagnostics: %s", report)
	}
	nativeTestDLL(t, engine, pe.IMAGE_FILE_MACHINE_AMD64, "engine x64")
	if _, _, err := ConfigureLaunch(inst, LaunchOptions{}); err == nil || !strings.Contains(err.Error(), "engine.dll") {
		t.Fatalf("incompatible host engine accepted: %v", err)
	}
	inst.NativeRoot = inst.GameDir
	if _, err := campaignInstallPath(inst); err == nil {
		t.Fatal("campaign accepted a destination inside stock HL2 content")
	}
}
