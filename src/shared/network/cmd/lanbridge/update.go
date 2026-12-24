package main

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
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
		Name  string `json:"name"`
		State string `json:"state"`
	} `json:"assets"`
}

type updateInfo struct {
	Version  string `json:"version"`
	Notes    string `json:"notes"`
	Download string `json:"download"`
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
	suffix := map[string]string{
		"darwin/arm64":  "macOS-arm64.dmg",
		"darwin/amd64":  "macOS-x86_64.dmg",
		"windows/arm64": "Windows-ARM64-Setup.exe",
		"windows/amd64": "Windows-x64-Setup.exe",
	}[platform]
	notes := strings.TrimSpace(strings.ReplaceAll(r.Body, "\r\n", "\n"))
	if suffix == "" || notes == "" || len([]rune(notes)) > 600 {
		return result, errRelease
	}
	// Never open a URL supplied by a release body or API response.
	name := "LanBridgeVPN-" + version + "-" + suffix
	for _, asset := range r.Assets {
		if asset.Name == name && asset.State == "uploaded" {
			return updateInfo{
				Version: version, Notes: notes,
				Download: "https://github.com/" + repository + "/releases/download/" + r.Tag + "/" + name,
			}, nil
		}
	}
	return result, errRelease
}

// Runs as the desktop user, independently of the VPN connection or system service.
// The installed version is compared locally and never included in the HTTP request.
func checkUpdate(ctx context.Context, in io.Reader, out io.Writer) error {
	input := bufio.NewScanner(io.LimitReader(in, 64))
	if !input.Scan() {
		return errRelease
	}
	client := &http.Client{Timeout: 10 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	req, err := http.NewRequestWithContext(ctx, "GET", "https://api.github.com/repos/"+repository+"/releases/latest", nil)
	if err != nil {
		return err
	}
	req.Header.Set("User-Agent", "LanBridgeVPN")
	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return errRelease
	}
	const limit = 512 << 10
	data, err := io.ReadAll(io.LimitReader(resp.Body, limit+1))
	var release githubRelease
	if err != nil || len(data) > limit || json.Unmarshal(data, &release) != nil {
		return errRelease
	}
	info, err := release.update(input.Text(), runtime.GOOS+"/"+runtime.GOARCH)
	if err != nil {
		return err
	}
	return json.NewEncoder(out).Encode(info)
}
