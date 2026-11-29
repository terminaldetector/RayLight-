#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 2 ]]; then
    echo "Usage: $0 Half-Life-Abaddon-Full-Windows.zip /path/to/go" >&2
    exit 2
fi
archive="$(realpath "$1")"
go_tool="$(realpath "$2")"
work="$(mktemp -d /tmp/abaddon-launcher-install.XXXXXX)"
trap 'rm -rf "$work"' EXIT

unzip -q "$archive" -d "$work"
bundle="$work/Half-Life-Abaddon"
(
    cd "$bundle"
    sha256sum -c --quiet SHA256SUMS
)
file "$bundle/AbaddonLauncher.exe"
mkdir "$work/test"
cp "$bundle/DRMD-6DOF/launcher/"*.go "$bundle/DRMD-6DOF/launcher/go.mod" "$work/test/"
cat > "$work/test/archive_install_smoke_test.go" <<'GOTEST'
package main

import (
    "os"
    "path/filepath"
    "strings"
    "testing"
)

func TestArchiveInstallSmoke(t *testing.T) {
    bundle := os.Getenv("ABADDON_SMOKE_BUNDLE")
    m, err := VerifyBundle(bundle)
    if err != nil { t.Fatal(err) }
    t.Logf("Verified complete archive manifest %s (%d payload files)", m.Revision, len(m.Files))

    for _, target := range []Target{TargetGMod, TargetHL2} {
        t.Run(string(target), func(t *testing.T) {
            install := gameAt(t, filepath.Join(t.TempDir(), "Игры Space"), target)
            if target == TargetGMod {
                // Also exercise the Windows UI's accepted direct GMod EXE selection.
                install, err = ValidateInstallation(install.Executable, target)
                if err != nil { t.Fatal(err) }
            }
            destination := filepath.Join(install.GameDir, "addons", "descent_scanner")
            if target == TargetHL2 { destination = filepath.Join(install.GameDir, "custom", "drmd") }
            note := filepath.Join(destination, "user", "notes.txt")
            unrelated := filepath.Join(install.GameDir, "unrelated", "keep.txt")
            put(t, note, "preserved")
            put(t, unrelated, "unrelated")
            installed, err := InstallBundle(bundle, install)
            if err != nil || installed != destination { t.Fatalf("install %q: %v", installed, err) }

            var receipt installReceipt
            if err := decodeJSONFile(filepath.Join(installed, receiptName), &receipt); err != nil { t.Fatal(err) }
            if receipt.Revision != m.Revision || receipt.Target != target { t.Fatalf("wrong receipt: %#v", receipt) }
            files := targetFiles(m.Files, target)
            if len(files) != len(receipt.Files) || len(files) == 0 { t.Fatalf("payload count %d / %d", len(files), len(receipt.Files)) }
            for _, item := range files {
                if err := checkFile(filepath.Join(installed, filepath.FromSlash(item.Path)), item, nil); err != nil { t.Fatal(err) }
            }
            t.Logf("Real installed payload: %d files in %s", len(files), installed)
            if get(t, note) != "preserved" || get(t, unrelated) != "unrelated" { t.Fatal("lost an unrelated file") }

            for _, item := range []string{"models/drmd/hopper_v1.mdl", "models/drmd/hopper_v1.vvd", "models/drmd/hopper_v1.dx90.vtx", "materials/models/drmd/hopper_shell.vmt"} {
                if err := regularFile(filepath.Join(installed, filepath.FromSlash(item))); err != nil { t.Fatal(err) }
            }
            if !strings.HasPrefix(get(t, filepath.Join(installed, "models", "drmd", "hopper_v1.mdl")), "IDST") {
                t.Fatal("missing compiled Source model header")
            }
            for _, file := range []string{"lua/entities/d6_hopper/init.lua", "lua/entities/d6_hopper_round/init.lua", "addon.json"} {
                _, err := os.Stat(filepath.Join(installed, filepath.FromSlash(file)))
                if (target == TargetGMod && err != nil) || (target == TargetHL2 && !os.IsNotExist(err)) {
                    t.Fatalf("wrong %s install content %s: %v", target, file, err)
                }
            }

            // Native gamemode stays an installable GMod addon and only GMod runs it.
            gamemode := filepath.Join(installed, "gamemodes", "abaddon_spider", "abaddon_spider.txt")
            if target == TargetGMod {
                if err := regularFile(gamemode); err != nil { t.Fatal(err) }
                for _, sceneFile := range []string{
                    "maps/d6_relay_vault.bsp",
                    "lua/autorun/d6_scenes.lua",
                    "lua/d6_attitude.lua",
                    "lua/d6_gate_view.lua",
                    "lua/d6_swarm.lua",
                    "lua/d6_patterns.lua",
                    "lua/d6_spatial.lua",
                    "lua/entities/d6_gravity_panel/init.lua",
                    "lua/entities/d6_spatial_volume/init.lua",
                    "lua/autorun/d6_actor_destruction.lua",
                    "lua/d6_shot_fx.lua",
                } {
                    if err := regularFile(filepath.Join(installed, filepath.FromSlash(sceneFile))); err != nil {
                        t.Fatal(err)
                    }
                }
                _, vaultArgs, err := ConfigureLaunch(install, LaunchOptions{Map: "d6_relay_vault", Graphics: "default"})
                if err != nil || !strings.Contains(strings.Join(vaultArgs, " "), "+map d6_relay_vault") {
                    t.Fatalf("Relay Vault launch contract failed: %v (%v)", vaultArgs, err)
                }
                if strings.Contains(strings.Join(vaultArgs, " "), "abaddon_spider") {
                    t.Fatal("Relay Vault started the Spider gamemode")
                }
                t.Logf("Relay Vault files and launch command prepared: %v", vaultArgs)
                put(t, filepath.Join(install.GameDir, "maps", spiderMap+".bsp"), "VBSP\x14\x00\x00\x00"+strings.Repeat("\x00", 64*16+4))
                _, spiderArgs, err := ConfigureLaunch(install, LaunchOptions{Map: spiderMap, Graphics: "default"})
                if err != nil || !strings.Contains(strings.Join(spiderArgs, " "), "+gamemode abaddon_spider +map gm_construct") {
                    t.Fatalf("Spider launch contract failed: %v (%v)", spiderArgs, err)
                }
                t.Logf("Spider launch command prepared: %v", spiderArgs)
            } else if _, err := os.Stat(gamemode); !os.IsNotExist(err) {
                t.Fatalf("GMod-only gamemode leaked into HL2 install: %v", err)
            }

            mapName := "d6_relay_vault"
            if target == TargetGMod && targetAllowsMap(target, "gm_flatgrass") {
                mapName = "gm_flatgrass"
                put(t, filepath.Join(install.GameDir, "maps", mapName+".bsp"), "VBSP\x14\x00\x00\x00"+strings.Repeat("\x00", 64*16+4))
            }
            exe, args, err := ConfigureLaunch(install, LaunchOptions{Map: mapName, Graphics: "default"})
            if err != nil || exe != install.Executable || !strings.Contains(strings.Join(args, " "), "+map "+mapName) {
                t.Fatalf("invalid launch arguments: %q %v (%v)", exe, args, err)
            }
            if target == TargetGMod && strings.Contains(strings.Join(args, " "), "abaddon_spider") {
                t.Fatal("Hopper launch started the Spider gamemode")
            }
            t.Logf("Launch command prepared for %s (not executed)", mapName)

            restored, err := RollbackInstallation(install)
            if err != nil || restored != destination || get(t, note) != "preserved" || get(t, unrelated) != "unrelated" {
                t.Fatalf("did not restore prior content: %q, %v", restored, err)
            }
            if _, err := os.Stat(filepath.Join(restored, "models", "drmd", "hopper_v1.mdl")); !os.IsNotExist(err) {
                t.Fatalf("rollback retained newly installed model: %v", err)
            }
        })
    }
}
GOTEST

(
    cd "$work/test"
    ABADDON_SMOKE_BUNDLE="$bundle" GOCACHE="${GOCACHE:-$work/go-cache}" "$go_tool" test -count=1 -v -run '^TestArchiveInstallSmoke$' .
)
