package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

type releaseTransport func(*http.Request) (*http.Response, error)

func (f releaseTransport) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func TestCheckUpdateOnlyDownloadsManifest(t *testing.T) {
	const manifest = "https://github.com/" + repository + "/releases/latest/download/update.json"
	const asset = "https://release-assets.githubusercontent.com/test/update.json"
	platform := runtime.GOOS + "/" + runtime.GOARCH
	url := releaseURL("0.9.8", platform)
	digest := strings.Repeat("b", 64)
	data := fmt.Sprintf(`{"tag_name":"v0.9.8","body":"更新说明","assets":[
		{"name":%q,"state":"uploaded","size":123,"digest":"sha256:%s"}]}`, path.Base(url), digest)
	original := http.DefaultTransport
	t.Cleanup(func() { http.DefaultTransport = original })
	for _, tc := range []struct {
		name, current  string
		status         int
		location, body string
		wantErr        bool
	}{
		{"new version", "0.9.7", 302, asset, data, false},
		{"already current", "0.9.8", 302, asset, data, false},
		{"missing manifest", "0.9.7", 404, "", "", true},
		{"rate limited", "0.9.7", 429, "", "", true},
		{"invalid manifest", "0.9.7", 302, asset, strings.Replace(data, digest, "bad", 1), true},
		{"untrusted redirect", "0.9.7", 302, "https://example.org/update.json", data, true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			http.DefaultTransport = releaseTransport(func(r *http.Request) (*http.Response, error) {
				status, body := 200, ""
				header := make(http.Header)
				switch r.URL.String() {
				case manifest:
					status = tc.status
					if tc.location != "" {
						header.Set("Location", tc.location)
					}
				case asset:
					body = tc.body
				default:
					t.Fatalf("unexpected request: %s", r.URL)
				}
				return &http.Response{StatusCode: status, Header: header, Body: io.NopCloser(strings.NewReader(body))}, nil
			})
			var out bytes.Buffer
			err := checkUpdate(t.Context(), strings.NewReader(tc.current+"\n"), &out)
			if (err != nil) != tc.wantErr {
				t.Fatalf("want error: %v, got: %v", tc.wantErr, err)
			}
			if tc.wantErr {
				if out.Len() != 0 {
					t.Fatal("failed check returned a version")
				}
				return
			}
			var got, want updateInfo
			if tc.current == "0.9.7" {
				want = updateInfo{Version: "0.9.8", Notes: "更新说明", Download: url, Size: 123, SHA256: digest}
			}
			if err := json.Unmarshal(out.Bytes(), &got); err != nil || got != want {
				t.Fatal(got, err)
			}
		})
	}
}

func TestReleaseSelection(t *testing.T) {
	var r githubRelease
	if err := json.Unmarshal([]byte(`{"tag_name":"v0.9.10","body":"- 更新内容\r\n- 修复",
        "assets":[
        {"name":"LanBridgeVPN-0.9.10-macOS-arm64.dmg","state":"uploaded","browser_download_url":"https://example.org/other"},
        {"name":"LanBridgeVPN-0.9.10-macOS-x86_64.dmg","state":"uploaded"},
        {"name":"LanBridgeVPN-0.9.10-Windows-ARM64-Setup.exe","state":"uploaded"},
        {"name":"LanBridgeVPN-0.9.10-Windows-x64-Setup.exe","state":"uploaded"}]}`), &r); err != nil {
		t.Fatal(err)
	}
	for i := range r.Assets {
		r.Assets[i].Size = 42
		r.Assets[i].Digest = "sha256:" + strings.Repeat("a", 64)
	}
	for i, platform := range []string{"darwin/arm64", "darwin/amd64", "windows/arm64", "windows/amd64"} {
		u, err := r.update("0.9.9", platform)
		if err != nil || u.Version != "0.9.10" || u.Notes != "- 更新内容\n- 修复" ||
			u.Download != "https://github.com/zhangmm1201/LanBridgeVPN/releases/download/v0.9.10/"+r.Assets[i].Name {
			t.Fatal(platform, u, err)
		}
	}
	for _, installed := range []string{"0.9.10", "0.10.0", "1.0.0"} {
		if u, err := r.update(installed, "windows/amd64"); err != nil || u != (updateInfo{}) {
			t.Fatal("not a newer release", installed, u, err)
		}
	}
	for _, change := range []func(*githubRelease){
		func(r *githubRelease) { r.Draft = true },
		func(r *githubRelease) { r.Prerelease = true },
		func(r *githubRelease) { r.Tag = "v0.9.11/other" },
		func(r *githubRelease) { r.Tag = "v0.9.11-rc.1" },
		func(r *githubRelease) { r.Body = "" },
		func(r *githubRelease) { r.Assets = r.Assets[1:] },
		func(r *githubRelease) { r.Assets[0].Size = 0 },
		func(r *githubRelease) { r.Assets[0].Digest = "sha256:123" },
		func(r *githubRelease) { r.Assets[0].State = "starter" },
	} {
		bad := r
		bad.Assets = append(r.Assets[:0:0], r.Assets...)
		change(&bad)
		if u, err := bad.update("0.9.3", "darwin/arm64"); err == nil || u != (updateInfo{}) {
			t.Fatal("accepted incomplete or invalid release", u)
		}
	}
}

func TestVerifiedDownload(t *testing.T) {
	data := strings.Repeat("installer", 20000)
	u := updateInfo{Size: int64(len(data)), SHA256: fmt.Sprintf("%x", sha256.Sum256([]byte(data)))}
	name := filepath.Join(t.TempDir(), "installer")
	for _, bad := range []string{data[:80], data + "x", "x" + data[1:]} {
		if saveUpdate(u, strings.NewReader(bad), &bytes.Buffer{}, name) == nil {
			t.Fatal("accepted invalid download")
		}
		for _, path := range []string{name, name + ".part"} {
			if _, err := os.Stat(path); !os.IsNotExist(err) {
				t.Fatal("stale file", path)
			}
		}
	}
	var progress bytes.Buffer
	if err := saveUpdate(u, strings.NewReader(data), &progress, name); err != nil {
		t.Fatal(err)
	}
	got, err := os.ReadFile(name)
	if err != nil || string(got) != data || !strings.HasSuffix(progress.String(), "99\n") || len(strings.Fields(progress.String())) < 2 {
		t.Fatal("wrong content or progress", err, progress.String())
	}
}
