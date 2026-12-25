package main

import (
	"bufio"
	"context"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"path"
	"runtime"
	"slices"
	"strconv"
	"strings"
	"time"
)

const repository = "zhangmm1201/LanBridgeVPN"

var errRelease = errors.New("invalid release metadata")

type githubRelease struct {
	Tag        string `json:"tag_name"`
	Body       string `json:"body"`
	Draft      bool   `json:"draft"`
	Prerelease bool   `json:"prerelease"`
	Assets     []struct {
		Name   string `json:"name"`
		State  string `json:"state"`
		Size   int64  `json:"size"`
		Digest string `json:"digest"`
	} `json:"assets"`
}

type updateInfo struct {
	Version  string `json:"version"`
	Notes    string `json:"notes"`
	Download string `json:"download"`
	Size     int64  `json:"size"`
	SHA256   string `json:"sha256"`
}

func (u updateInfo) valid(platform string) bool {
	_, err := versionParts(u.Version)
	hash, decode := hex.DecodeString(u.SHA256)
	return err == nil && decode == nil && len(hash) == 32 && u.Size > 0 && u.Size <= 256<<20 &&
		u.Download != "" && u.Download == releaseURL(u.Version, platform)
}

func versionParts(text string) ([]int, error) {
	parts := strings.Split(text, ".")
	if len(parts) != 3 {
		return nil, errRelease
	}
	numbers := make([]int, 3)
	for i, part := range parts {
		value, err := strconv.ParseUint(part, 10, 16)
		if err != nil || strconv.Itoa(int(value)) != part {
			return nil, errRelease
		}
		numbers[i] = int(value)
	}
	return numbers, nil
}

func (r githubRelease) update(current, platform string) (updateInfo, error) {
	var result updateInfo
	if r.Draft || r.Prerelease || !strings.HasPrefix(r.Tag, "v") {
		return result, errRelease
	}
	installed, err := versionParts(current)
	if err != nil {
		return result, err
	}
	version := r.Tag[1:]
	available, err := versionParts(version)
	if err != nil || slices.Compare(available, installed) <= 0 {
		return result, err
	}
	notes := strings.TrimSpace(strings.ReplaceAll(r.Body, "\r\n", "\n"))
	if notes == "" || len([]rune(notes)) > 600 {
		return result, errRelease
	}
	url := releaseURL(version, platform)
	for _, asset := range r.Assets {
		if asset.Name == path.Base(url) && asset.State == "uploaded" &&
			strings.HasPrefix(asset.Digest, "sha256:") {
			info := updateInfo{Version: version, Notes: notes, Download: url, Size: asset.Size,
				SHA256: strings.TrimPrefix(asset.Digest, "sha256:")}
			if info.valid(platform) {
				return info, nil
			}
		}
	}
	return result, errRelease
}

func releaseURL(version, platform string) string {
	suffix := map[string]string{
		"darwin/arm64":  "macOS-arm64.dmg",
		"darwin/amd64":  "macOS-x86_64.dmg",
		"windows/arm64": "Windows-ARM64-Setup.exe",
		"windows/amd64": "Windows-x64-Setup.exe",
	}[platform]
	if suffix == "" {
		return ""
	}
	return "https://github.com/" + repository + "/releases/download/v" + version + "/LanBridgeVPN-" + version + "-" + suffix
}

// Runs as the desktop user, independently of the VPN connection or system service.
// The installed version is compared locally and never included in the HTTP request.
func checkUpdate(ctx context.Context, in io.Reader, out io.Writer) error {
	input := bufio.NewScanner(io.LimitReader(in, 64))
	if !input.Scan() {
		return errRelease
	}
	current := input.Text()
	if _, err := versionParts(current); err != nil {
		return err
	}
	// Prefer the release attachment so clients behind one public IP do not
	// consume a shared API quota. Keep both attempts within the desktop timeout.
	client := &http.Client{Timeout: 6 * time.Second, CheckRedirect: assetRedirect}
	info, err := fetchUpdate(ctx, client, "https://github.com/"+repository+"/releases/latest/download/update.json", current)
	if err != nil && ctx.Err() == nil {
		client.CheckRedirect = func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
		info, err = fetchUpdate(ctx, client, "https://api.github.com/repos/"+repository+"/releases/latest", current)
	}
	if err != nil {
		return err
	}
	return json.NewEncoder(out).Encode(info)
}

func fetchUpdate(ctx context.Context, client *http.Client, url, current string) (updateInfo, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return updateInfo{}, err
	}
	req.Header.Set("User-Agent", "LanBridgeVPN")
	resp, err := client.Do(req)
	if err != nil {
		return updateInfo{}, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return updateInfo{}, errRelease
	}
	const limit = 512 << 10
	data, err := io.ReadAll(io.LimitReader(resp.Body, limit+1))
	var release githubRelease
	if err != nil || len(data) > limit || json.Unmarshal(data, &release) != nil {
		return updateInfo{}, errRelease
	}
	return release.update(current, runtime.GOOS+"/"+runtime.GOARCH)
}
