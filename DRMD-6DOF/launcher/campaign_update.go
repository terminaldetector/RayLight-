package main

import (
	"archive/zip"
	"crypto/sha256"
	"debug/pe"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"time"
)

const (
	campaignRepoAPI   = "https://api.github.com/repos/terminaldetector/RayLight-"
	campaignZipName   = "Half-Life-Abaddon-HL2-Campaign-Windows.zip"
	campaignTagPrefix = "abaddon-hl2-campaign-"
	maxUpdateDownload = 256 << 20
	maxUpdateExpanded = 768 << 20
)

type campaignAsset struct {
	ID                  int64
	Name, State, Digest string
	Size                int64
}

type campaignRelease struct {
	Tag       string    `json:"tag_name"`
	Revision  string    `json:"target_commitish"`
	Published time.Time `json:"published_at"`
	Draft     bool
	Assets    []campaignAsset
}

func updateClient() *http.Client {
	return &http.Client{
		Timeout: 4 * time.Minute,
		CheckRedirect: func(req *http.Request, via []*http.Request) error {
			// Release binaries are served by GitHub's HTTPS asset CDN.
			u := req.URL
			if len(via) > 3 || u.Scheme != "https" || u.User != nil ||
				(u.Host != "release-assets.githubusercontent.com" && u.Host != "objects.githubusercontent.com") {
				return errors.New("переадресация за пределы GitHub Releases")
			}
			return nil
		},
	}
}

func updateResponse(client *http.Client, route, accept string) (io.ReadCloser, error) {
	req, err := http.NewRequest(http.MethodGet, campaignRepoAPI+route, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Accept", accept)
	req.Header.Set("User-Agent", "Abaddon-HL2-Launcher")
	response, err := client.Do(req)
	if err != nil {
		// Signed temporary CDN URLs do not belong in launcher diagnostics.
		var requestErr *url.Error
		if errors.As(err, &requestErr) {
			err = requestErr.Err
		}
		return nil, fmt.Errorf("GitHub Releases: %w", err)
	}
	if response.StatusCode != http.StatusOK {
		response.Body.Close()
		return nil, fmt.Errorf("GitHub Releases: HTTP %d", response.StatusCode)
	}
	return response.Body, nil
}

func readUpdateMetadata(client *http.Client, route string, result any) error {
	response, err := updateResponse(client, route, "application/vnd.github+json")
	if err != nil {
		return err
	}
	defer response.Close()
	data, err := io.ReadAll(io.LimitReader(response, 8<<20))
	if err != nil {
		return err
	}
	return json.Unmarshal(data, result)
}

func newestCampaign(client *http.Client) (campaignRelease, campaignAsset, error) {
	// The /latest endpoint excludes prereleases and can return a different project.
	var releases []campaignRelease
	var best campaignRelease
	var asset campaignAsset
	if err := readUpdateMetadata(client, "/releases?per_page=100", &releases); err != nil {
		return best, asset, err
	}
	for _, release := range releases {
		if release.Draft || !release.Published.After(best.Published) || !strings.HasPrefix(release.Tag, campaignTagPrefix) {
			continue
		}
		for _, file := range release.Assets {
			if file.Name == campaignZipName && file.State == "uploaded" {
				best, asset = release, file
				break
			}
		}
	}
	if asset.ID == 0 {
		return best, asset, errors.New("в GitHub Releases нет опубликованной кампании Abaddon")
	}
	suffix := strings.TrimPrefix(best.Tag, campaignTagPrefix)
	digest, ok := strings.CutPrefix(asset.Digest, "sha256:")
	if !validHex(best.Revision, 20) || len(suffix) < 7 || !strings.HasPrefix(best.Revision, suffix) ||
		asset.ID < 1 || asset.Size <= 0 || asset.Size > maxUpdateDownload || !ok || !validHex(digest, sha256.Size) {
		return best, asset, errors.New("выпуск кампании содержит неверную ревизию, размер или SHA-256")
	}
	return best, asset, nil
}

func downloadCampaign(client *http.Client, asset campaignAsset, dir string) (string, error) {
	// Construct the asset URL from the pinned repository and numeric ID.
	body, err := updateResponse(client, fmt.Sprintf("/releases/assets/%d", asset.ID), "application/octet-stream")
	if err != nil {
		return "", err
	}
	defer body.Close()
	file, err := os.CreateTemp(dir, ".download-*.zip")
	if err != nil {
		return "", err
	}
	digest := sha256.New()
	n, err := io.Copy(io.MultiWriter(file, digest), io.LimitReader(body, asset.Size+1))
	closeErr := file.Close()
	if err == nil {
		err = closeErr
	}
	if err == nil && (n != asset.Size || !strings.EqualFold(asset.Digest, "sha256:"+hex.EncodeToString(digest.Sum(nil)))) {
		err = errors.New("размер или SHA-256 архива не совпадает с GitHub Releases")
	}
	if err != nil {
		os.Remove(file.Name())
		return "", err
	}
	return file.Name(), nil
}

func extractUpdateFile(entry *zip.File, target string) error {
	if err := os.MkdirAll(filepath.Dir(target), 0700); err != nil {
		return err
	}
	input, err := entry.Open()
	if err != nil {
		return err
	}
	defer input.Close()
	file, err := os.OpenFile(target, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err != nil {
		return err
	}
	n, err := io.Copy(file, io.LimitReader(input, int64(entry.UncompressedSize64)+1))
	closeErr := file.Close()
	if err != nil {
		return err
	}
	if n != int64(entry.UncompressedSize64) {
		return errors.New("повреждён файл обновления " + entry.Name)
	}
	return closeErr
}

func unpackCampaign(archive, dir, revision string) error {
	z, err := zip.OpenReader(archive)
	if err != nil {
		return err
	}
	defer z.Close()
	if len(z.File) > 10000 {
		return errors.New("слишком много файлов в архиве кампании")
	}
	remaining := uint64(maxUpdateExpanded)
	seen := map[string]bool{}
	payloadFiles := 0
	for _, entry := range z.File {
		name, ok := strings.CutPrefix(entry.Name, "Half-Life-Abaddon-HL2-Campaign/")
		lower := strings.ToLower(name)
		if !ok || !entry.Mode().IsRegular() || pathSafe(name) != nil || seen[lower] || entry.UncompressedSize64 > remaining {
			return fmt.Errorf("недопустимый файл обновления %q", entry.Name)
		}
		seen[lower] = true
		remaining -= entry.UncompressedSize64
		switch name {
		case "BUILD_INFO.json", "SHA256SUMS", "GO_LICENSE.txt", "START_HERE_RU.md", "Start HL2 Campaign.cmd", "AbaddonLauncher.exe", "abaddon-build.json":
		default:
			sub, ok := strings.CutPrefix(name, campaignDirectory+"/")
			payloadFiles++
			if !ok || !campaignUpdatePath(sub) {
				return fmt.Errorf("файл вне состава кампании %q", name)
			}
		}
		if err := extractUpdateFile(entry, filepath.Join(dir, filepath.FromSlash(name))); err != nil {
			return err
		}
	}
	manifest, err := VerifyBundle(dir)
	if err != nil {
		return err
	}
	if len(manifest.Files) != payloadFiles || !campaignPackage(manifest) || manifest.Channel != "hl2-native-campaign" || manifest.Revision != revision {
		return errors.New("проект или ревизия манифеста не совпадает с выпуском")
	}
	launcher, err := pe.Open(filepath.Join(dir, "AbaddonLauncher.exe"))
	if err != nil {
		return err
	}
	defer launcher.Close()
	gui, ok := launcher.OptionalHeader.(*pe.OptionalHeader64)
	if !ok || launcher.Machine != pe.IMAGE_FILE_MACHINE_AMD64 || launcher.Characteristics&pe.IMAGE_FILE_DLL != 0 || gui.Subsystem != pe.IMAGE_SUBSYSTEM_WINDOWS_GUI {
		return errors.New("неверный формат AbaddonLauncher.exe")
	}
	return validateCampaignMod(filepath.Join(dir, campaignDirectory))
}

func campaignUpdatePath(name string) bool {
	switch name {
	case "LICENSE", "thirdpartylegalnotices.txt", "gameinfo.txt", "bin/client.dll", "bin/server.dll", "cfg/abaddon_campaign_controls.cfg":
		return true
	}
	// Reserve all save files, user configs and executables outside the two game DLLs.
	dir, _, _ := strings.Cut(name, "/")
	switch dir {
	case "materials", "models", "maps", "resource", "scripts", "particles", "sound":
		switch strings.ToLower(filepath.Ext(name)) {
		case ".vmt", ".vtf", ".mdl", ".vtx", ".vvd", ".phy", ".ani", ".bsp", ".txt", ".res", ".pcf", ".wav", ".mp3":
			return true
		}
	}
	return false
}

// A successful update returns a verified portable bundle beside the launcher
// preferences. The running EXE is never replaced or restarted.
func updateCampaign(client *http.Client, inst Installation, cache string, gameRunning func() bool) (message, folder string, err error) {
	if inst.Target != TargetHL2Campaign {
		return "", "", errors.New("выберите профиль кампании HL2")
	}
	if err := validateCampaignBase(inst); err != nil {
		return "", "", err
	}
	destination, err := campaignInstallPath(inst)
	if err != nil {
		return "", "", err
	}
	var receipt installReceipt
	receiptFile := filepath.Join(destination, receiptName)
	if _, err := os.Lstat(receiptFile); err == nil {
		if err := decodeJSONFile(receiptFile, &receipt); err != nil {
			return "", "", err
		}
		if receipt.Schema != 1 || receipt.Owner != launcherOwner || receipt.Project != campaignProject || receipt.Target != inst.Target || !validHex(receipt.Revision, 20) || validateFiles(receipt.Files) != nil {
			return "", "", errors.New("установленная копия принадлежит другому проекту")
		}
	} else if !os.IsNotExist(err) {
		return "", "", err
	}
	release, asset, err := newestCampaign(client)
	if err != nil {
		return "", "", err
	}
	if receipt.Revision == release.Revision {
		return "Установлена актуальная версия " + release.Tag, "", nil
	}
	if receipt.Revision != "" {
		var comparison struct{ Status string }
		route := "/compare/" + receipt.Revision + "..." + release.Revision + "?per_page=1"
		if err := readUpdateMetadata(client, route, &comparison); err != nil {
			return "", "", err
		}
		if comparison.Status != "ahead" {
			return "", "", errors.New("выпуск GitHub не продолжает установленную ревизию. Автоматический откат отменён")
		}
	}
	if err := noLinks(cache, true); err != nil {
		return "", "", err
	}
	if err := os.MkdirAll(cache, 0700); err != nil {
		return "", "", err
	}
	archive, err := downloadCampaign(client, asset, cache)
	if err != nil {
		return "", "", err
	}
	defer os.Remove(archive)
	stage, err := os.MkdirTemp(cache, release.Revision[:12]+"-")
	if err != nil {
		return "", "", err
	}
	defer func() {
		if err != nil {
			os.RemoveAll(stage)
		}
	}()
	if err := unpackCampaign(archive, stage, release.Revision); err != nil {
		return "", "", err
	}
	if gameRunning() {
		return "", "", errors.New("закройте игру перед установкой обновления")
	}
	if _, err := InstallBundle(stage, inst); err != nil {
		return "", "", err
	}
	return "Установлена " + release.Tag + ". Нажмите «Запустить».\nНовый лаунчер находится в папке выпуска. Закройте это окно перед его запуском.\n" + stage, stage, nil
}
