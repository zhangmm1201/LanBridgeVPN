package main

import (
	"encoding/json"
	"testing"
)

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
		func(r *githubRelease) { r.Assets[0].State = "starter" },
	} {
		bad := r
		change(&bad)
		if u, err := bad.update("0.9.3", "darwin/arm64"); err == nil || u != (updateInfo{}) {
			t.Fatal("accepted incomplete or invalid release", u)
		}
	}
}
