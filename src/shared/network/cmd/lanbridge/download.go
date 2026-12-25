package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"runtime"
	"strings"
	"time"
)

// Release manifests and installers use the same GitHub asset redirects.
func assetRedirect(req *http.Request, via []*http.Request) error {
	if len(via) > 4 || req.URL.Scheme != "https" || req.URL.User != nil {
		return errRelease
	}
	switch req.URL.Host {
	case "github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com":
		return nil
	}
	return errRelease
}

// The desktop client supplies a private, empty working directory. Only publish
// the final filename after both the length and the release digest match.
func downloadUpdate(ctx context.Context, in io.Reader, out io.Writer) error {
	var u updateInfo
	if json.NewDecoder(io.LimitReader(in, 8192)).Decode(&u) != nil || !u.valid(runtime.GOOS+"/"+runtime.GOARCH) {
		return errRelease
	}
	client := http.Client{Timeout: 30 * time.Minute, CheckRedirect: assetRedirect}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u.Download, nil)
	if err != nil {
		return err
	}
	req.Header.Set("User-Agent", "LanBridgeVPN")
	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK || (resp.ContentLength >= 0 && resp.ContentLength != u.Size) {
		return errRelease
	}
	name := "Update.dmg"
	if runtime.GOOS == "windows" {
		name = "Setup.exe"
	}
	return saveUpdate(u, resp.Body, out, name)
}

func saveUpdate(u updateInfo, body io.Reader, progress io.Writer, name string) error {
	part := name + ".part"
	f, err := os.OpenFile(part, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err != nil {
		return err
	}
	defer os.Remove(part)
	defer f.Close()
	h := sha256.New()
	w := io.MultiWriter(f, h)
	var total int64
	last := int64(-1)
	buf := make([]byte, 64<<10)
	for {
		n, err := body.Read(buf)
		total += int64(n)
		if total > u.Size {
			return errRelease
		}
		if _, writeErr := w.Write(buf[:n]); writeErr != nil {
			return writeErr
		}
		if percent := min(total*100/u.Size, 99); percent != last {
			if _, e := fmt.Fprintln(progress, percent); e != nil {
				return e
			}
			last = percent
		}
		if err == io.EOF {
			break
		}
		if err != nil {
			return err
		}
	}
	if total != u.Size || !strings.EqualFold(hex.EncodeToString(h.Sum(nil)), u.SHA256) {
		return errRelease
	}
	if err := f.Close(); err != nil {
		return err
	}
	return os.Rename(part, name)
}
