package main

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"debug/pe"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func updateFixture(t *testing.T, extra string) []byte {
	t.Helper()
	root := campaignTestBundle(t, "b")
	m, err := LoadManifest(root)
	if err != nil {
		t.Fatal(err)
	}
	m.Channel = "hl2-native-campaign"
	writeManifest(t, root, m)
	nativeTestPE(t, filepath.Join(root, "AbaddonLauncher.exe"), pe.IMAGE_FILE_MACHINE_AMD64, pe.IMAGE_FILE_EXECUTABLE_IMAGE, "")
	var buf bytes.Buffer
	bundle := zip.NewWriter(&buf)
	add := func(name, content string) {
		f, err := bundle.Create("Half-Life-Abaddon-HL2-Campaign/" + name)
		if err != nil {
			t.Fatal(err)
		}
		if _, err = io.WriteString(f, content); err != nil {
			t.Fatal(err)
		}
	}
	for _, name := range []string{"abaddon-build.json", "AbaddonLauncher.exe"} {
		add(name, get(t, filepath.Join(root, name)))
	}
	for _, item := range m.Files {
		path := campaignDirectory + "/" + item.Path
		data := get(t, filepath.Join(root, path))
		if extra == "tamper" && item.Path == "gameinfo.txt" {
			data += " "
		}
		add(path, data)
	}
	if extra != "" && extra != "tamper" {
		add(extra, "unexpected")
	}
	if err := bundle.Close(); err != nil {
		t.Fatal(err)
	}
	return buf.Bytes()
}

type releaseFixture func(*http.Request) (*http.Response, error)

func (f releaseFixture) RoundTrip(req *http.Request) (*http.Response, error) { return f(req) }

func TestCampaignUpdate(t *testing.T) {
	inst := gameAt(t, filepath.Join(t.TempDir(), "HL2"), TargetHL2Campaign)
	nativeTestPE(t, inst.Executable, pe.IMAGE_FILE_MACHINE_I386, pe.IMAGE_FILE_EXECUTABLE_IMAGE, "")
	nativeTestDLL(t, filepath.Join(inst.Root, "bin", "engine.dll"), pe.IMAGE_FILE_MACHINE_I386, "engine")
	destination, err := InstallBundle(campaignTestBundle(t, "a"), inst)
	if err != nil {
		t.Fatal(err)
	}
	config := filepath.Join(destination, "cfg", "config.cfg")
	save := filepath.Join(destination, "save", "player.sav")
	put(t, config, "local controls")
	put(t, save, "saved progress")
	archive := updateFixture(t, "")
	latest := strings.Repeat("b", 40)
	digest := fmt.Sprintf("sha256:%x", sha256.Sum256(archive))
	comparison := "ahead"
	downloads := 0
	client := updateClient()
	client.Transport = releaseFixture(func(req *http.Request) (*http.Response, error) {
		if req.Method != "GET" || req.Body != nil || req.Header.Get("Authorization") != "" {
			t.Fatal("unexpected data sent to release service")
		}
		var body []byte
		switch req.URL.String() {
		case campaignRepoAPI + "/releases?per_page=100":
			body, _ = json.Marshal([]any{
				map[string]any{"published_at": "2026-03-03T00:00:00Z", "tag_name": "granada-update"},
				map[string]any{"draft": true, "published_at": "2026-03-02T00:00:00Z", "tag_name": campaignTagPrefix + "ccccccc"},
				map[string]any{"prerelease": true, "published_at": "2026-03-01T00:00:00Z", "tag_name": campaignTagPrefix + latest[:7],
					"target_commitish": latest, "assets": []campaignAsset{{ID: 7, Name: campaignZipName, State: "uploaded", Size: int64(len(archive)), Digest: digest}}},
			})
		case campaignRepoAPI + "/compare/" + strings.Repeat("a", 40) + "..." + latest + "?per_page=1":
			body, _ = json.Marshal(map[string]string{"status": comparison})
		case campaignRepoAPI + "/releases/assets/7":
			downloads++
			body = archive
		default:
			t.Fatalf("untrusted request %s", req.URL)
		}
		return &http.Response{StatusCode: 200, Body: io.NopCloser(bytes.NewReader(body))}, nil
	})
	cache := t.TempDir()
	gameOpen := false
	run := func() (string, error) {
		_, folder, err := updateCampaign(client, inst, cache, func() bool { return gameOpen })
		return folder, err
	}
	comparison = "behind"
	if _, err = run(); err == nil || downloads != 0 {
		t.Fatal("downgrade allowed")
	}
	comparison = "ahead"
	archive[10] ^= 1
	if _, err = run(); err == nil || !strings.Contains(err.Error(), "SHA-256") {
		t.Fatalf("bad digest accepted: %v", err)
	}
	archive[10] ^= 1
	gameOpen = true
	if _, err = run(); err == nil {
		t.Fatal("game started during download")
	}
	if entries, err := os.ReadDir(cache); err != nil || len(entries) != 0 {
		t.Fatal("failed download left an update package behind")
	}
	gameOpen = false
	folder, err := run()
	if err != nil {
		t.Fatal(err)
	}
	if regularFile(filepath.Join(folder, "AbaddonLauncher.exe")) != nil || get(t, config) != "local controls" || get(t, save) != "saved progress" {
		t.Fatal("new launcher, config or saves missing")
	}
	before := downloads
	if folder, err = run(); err != nil || folder != "" || downloads != before {
		t.Fatalf("repeat download: %v", err)
	}
	put(t, save, "newer progress")
	userScript := filepath.Join(destination, "cfg", "flight.cfg")
	put(t, userScript, "custom flight binds")
	if _, err = RollbackInstallation(inst); err != nil || get(t, save) != "newer progress" || get(t, config) != "local controls" || get(t, userScript) != "custom flight binds" {
		t.Fatalf("rollback: %v", err)
	}
}

func TestRejectUnsafeCampaignUpdates(t *testing.T) {
	for _, entry := range []string{"tamper", "../outside", "abaddon_campaign/cfg/config.cfg", "abaddon_campaign/bin/other.dll", "abaddon_campaign/materials/orphan.vmt"} {
		dir := t.TempDir()
		name := filepath.Join(dir, "update.zip")
		put(t, name, string(updateFixture(t, entry)))
		if err := unpackCampaign(name, filepath.Join(dir, "bundle"), strings.Repeat("b", 40)); err == nil {
			t.Errorf("accepted unsafe entry %q", entry)
		}
	}
	for _, target := range []string{"http://release-assets.githubusercontent.com/file", "https://github.com.evil.example/file", "https://user@objects.githubusercontent.com/file"} {
		req, err := http.NewRequest(http.MethodGet, target, nil)
		if err != nil {
			t.Fatal(err)
		}
		if updateClient().CheckRedirect(req, nil) == nil {
			t.Errorf("allowed redirect %s", target)
		}
	}
}
