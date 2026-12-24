package nic

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"os/exec"
	"path/filepath"
	"sync/atomic"
	"time"

	"golang.org/x/sys/windows"
)

// Static command only: DNS configuration is typed data on stdin. No user-supplied
// text becomes PowerShell code. The service owns at most one live tunnel.
const dnsScript = `
$ErrorActionPreference='Stop'
$label='LanBridge VPN (temporary)'
$owner='LanBridgeVPN:245f0620-048f-4775-9685-b384cbbea687'
function Remove-Owned {
    $owned = @(Get-DnsClientNrptRule | Where-Object { $_.DisplayName -eq $label -and $_.Comment -eq $owner })
    foreach($r in $owned){ Remove-DnsClientNrptRule -Name $r.Name -Force }
    if($owned.Count){ Clear-DnsClientCache }
}
try {
    $plan = [Console]::In.ReadToEnd() | ConvertFrom-Json
    Remove-Owned
    if(!$plan.domains){ exit 0 }
    $other = @(Get-DnsClientNrptRule) + @(Get-DnsClientNrptPolicy -Effective)
    $names = @()
    foreach($d in $plan.domains){
        foreach($r in $other){ foreach($ns in $r.Namespace){
            if(!$ns){continue}
            $n=$ns.Trim('.').ToLowerInvariant()
            if(!$n -or $d -eq $n -or $d.EndsWith('.'+$n) -or $n.EndsWith('.'+$d)){exit 12}
        }}
        $names += $d; $names += ('.'+$d)
    }
    foreach($name in $names){
        Add-DnsClientNrptRule -Namespace $name -NameServers $plan.servers -DisplayName $label -Comment $owner
    }
    $effective = @(Get-DnsClientNrptPolicy -Effective)
    foreach($name in $names){
        $hits = @($effective | Where-Object { $_.Namespace -contains $name })
        if(!$hits.Count){throw 'NRPT is not effective'}
    }
    Clear-DnsClientCache
} catch { Remove-Owned; exit 13 }
`

func runDNS(plan []byte) error {
	system, err := windows.GetSystemDirectory()
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, filepath.Join(system, `WindowsPowerShell\v1.0\powershell.exe`), "-NoLogo", "-NoProfile", "-NonInteractive", "-Command", dnsScript)
	cmd.Stdin = bytes.NewReader(plan)
	if err := cmd.Run(); err != nil {
		if cmd.ProcessState != nil && cmd.ProcessState.ExitCode() == 12 {
			return errors.New("内网域名与 Windows 已有 DNS 策略冲突")
		}
		return errors.New("Windows 未能应用或清理内网 DNS 策略，请联系管理员检查 NRPT")
	}
	return nil
}

var dirtyDNS atomic.Bool

func NeedsDNSCleanup() bool { return dirtyDNS.Load() }
func CleanDNS() error {
	err := runDNS([]byte(`{}`))
	dirtyDNS.Store(err != nil)
	return err
}
func applyDNS(s Settings) error {
	data, err := json.Marshal(map[string]any{"domains": s.DNSDomains, "servers": s.DNS})
	if err != nil {
		return err
	}
	dirtyDNS.Store(true)
	if err = runDNS(data); err != nil {
		return errors.Join(err, CleanDNS())
	}
	return nil
}
