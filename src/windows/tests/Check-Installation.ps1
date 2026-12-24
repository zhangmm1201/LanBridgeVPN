# Windows PowerShell 5.1+. Read-only checks; the user controls the live VPN in the GUI.
[CmdletBinding()]
param([switch]$Interactive, [string]$InternalUrl, [string]$SecondUrl,
      [string]$ExpectedInstallLocation, [switch]$ExpectLaunched,
      [ValidateSet('x64', 'arm64')][string]$ExpectedArchitecture)
$ErrorActionPreference = 'Stop'
function Check($condition, [string]$message) {
    if (!$condition) { throw $message }
    Write-Host ('PASS ' + $message) -ForegroundColor Green
}
if (![Environment]::Is64BitProcess) {throw 'Use a 64-bit PowerShell window.'}
function NativeArchitecture {
    $processor = Get-CimInstance Win32_Processor | Select-Object -First 1
    switch ([int]$processor.Architecture) {
        9  { return 'x64' }
        12 { return 'arm64' }
        default { throw "Unsupported native processor architecture: $($processor.Architecture)" }
    }
}
$nativeArchitecture = NativeArchitecture
if ($ExpectedArchitecture) {
    Check ($nativeArchitecture -eq $ExpectedArchitecture) "Native Windows architecture is $ExpectedArchitecture"
}
$product = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\LanBridgeVPN'
$root = $product.InstallLocation
Check ($root -and (Test-Path -LiteralPath $root -PathType Container)) "Registered install folder: $root"
Check ($product.Architecture -eq $nativeArchitecture) "Registered package architecture is $nativeArchitecture"
if ($ExpectedInstallLocation) {
    Check ([IO.Path]::GetFullPath($ExpectedInstallLocation).TrimEnd('\') -eq $root) 'Installed at the chosen location'
}
$dir = Join-Path $root 'app'
$client = Join-Path $dir 'LanBridgeVPN.exe'
$uninstaller = Join-Path $root 'Uninstall.exe'
Check ((Test-Path -LiteralPath $uninstaller -PathType Leaf) -and $product.UninstallString -eq ('"' + $uninstaller + '"')) 'Uninstall command'
Check ($product.DisplayIcon -eq $client) 'Installed application icon'
$shell = New-Object -ComObject WScript.Shell
foreach ($folder in @('CommonDesktopDirectory', 'CommonPrograms')) {
    $link = Join-Path ([Environment]::GetFolderPath($folder)) ($product.DisplayName + '.lnk')
    Check (Test-Path -LiteralPath $link -PathType Leaf) "$folder shortcut exists"
    $shortcut = $shell.CreateShortcut($link)
    Check ($shortcut.TargetPath -eq $client -and $shortcut.WorkingDirectory -eq $dir) "$folder shortcut target and working directory"
}
if ($ExpectLaunched) {
    $session = (Get-Process -Id $PID).SessionId
    $deadline = (Get-Date).AddSeconds(15)
    do {
        $processes = @(Get-Process -Name LanBridgeVPN -ErrorAction SilentlyContinue | Where-Object {
            $_.SessionId -eq $session -and $_.Path -eq $client -and $_.MainWindowHandle -ne 0
        })
        if ($processes.Count) { break }
        Start-Sleep -Milliseconds 250
    } while ((Get-Date) -lt $deadline)
    Check ($processes.Count -eq 1) 'One client window opened from the installed location'
    $app = Get-CimInstance Win32_Process -Filter "ProcessId=$($processes[0].Id)"
    $owner = Invoke-CimMethod -InputObject $app -MethodName GetOwnerSid
    Check ($owner.Sid -eq [Security.Principal.WindowsIdentity]::GetCurrent().User.Value) 'Client belongs to the current desktop user'
}
$service = Get-CimInstance Win32_Service -Filter "Name='LanBridgeVPN'"
Check ($service.State -eq 'Running' -and $service.PathName -eq ('"' + $dir + '\LanBridgeService.exe" service')) 'Network service is running from the registered location'
function Get-PeMachine([string]$path) {
    $stream = [IO.File]::OpenRead($path)
    $reader = [IO.BinaryReader]::new($stream)
    try {
        if ($reader.ReadUInt16() -ne 0x5A4D) { throw "Not a PE file: $path" }
        $stream.Position = 0x3C
        $peOffset = $reader.ReadUInt32()
        $stream.Position = $peOffset
        if ($reader.ReadUInt32() -ne 0x00004550) { throw "Not a PE file: $path" }
        return $reader.ReadUInt16()
    } finally {
        $reader.Dispose()
        $stream.Dispose()
    }
}
Check (Test-Path -LiteralPath (Join-Path $dir 'PresentationFramework.dll') -PathType Leaf) 'WPF framework'
$deps = Get-Content -LiteralPath (Join-Path $dir 'LanBridgeVPN.deps.json') -Raw -Encoding UTF8 | ConvertFrom-Json
Check ($deps.runtimeTarget.name -like "*/win-$nativeArchitecture") "Runtime matches $nativeArchitecture"
$machine = if ($nativeArchitecture -eq 'arm64') { 0xAA64 } else { 0x8664 }
foreach ($file in @('LanBridgeVPN.exe','LanBridgeService.exe','wintun.dll','coreclr.dll',
                    'hostfxr.dll','hostpolicy.dll','wpfgfx_cor3.dll','PresentationNative_cor3.dll')) {
    Check (Test-Path -LiteralPath (Join-Path $dir $file)) $file
    Check ((Get-PeMachine (Join-Path $dir $file)) -eq $machine) "$file matches $nativeArchitecture"
}
$driver = Get-AuthenticodeSignature (Join-Path $dir 'wintun.dll')
Check ($driver.Status -eq 'Valid') 'Wintun signature'
function Defaults {
    @(Get-NetRoute -PolicyStore ActiveStore | Where-Object { $_.DestinationPrefix -in @('0.0.0.0/0','::/0','0.0.0.0/1','128.0.0.0/1') } |
        ForEach-Object { "$($_.InterfaceIndex)|$($_.DestinationPrefix)|$($_.NextHop)|$($_.RouteMetric)" } | Sort-Object) -join ','
}
function OwnedRules {
    @(Get-DnsClientNrptRule | Where-Object { $_.Comment -eq 'LanBridgeVPN:245f0620-048f-4775-9685-b384cbbea687' -and $_.DisplayName -eq 'LanBridge VPN (temporary)' })
}
function Resolvers {
    @(Get-DnsClientServerAddress | Where-Object { $_.ServerAddresses -and $_.InterfaceAlias -ne 'LanBridge VPN' } |
        ForEach-Object { "$($_.InterfaceIndex)|$($_.ServerAddresses -join ',')" } | Sort-Object) -join ';'
}
function Adapter { Get-NetAdapter -Name 'LanBridge VPN' -ErrorAction SilentlyContinue }
Check (!(Adapter) -and !(OwnedRules)) 'Start disconnected with no stale DNS rules'
$routes = Defaults; $dns = Resolvers
if (!$Interactive) { return }
Read-Host 'Select and connect a test profile in LanBridge, then press Enter'
$nic = Adapter
Check ($nic.Status -eq 'Up') 'Wintun adapter is up'
Check ((Defaults) -eq $routes) 'Default routes unchanged'
Check ((Resolvers) -eq $dns) 'Local DNS servers unchanged'
$report = @(Get-NetRoute -InterfaceIndex $nic.ifIndex -AddressFamily IPv4)
Check ($report.Count -gt 0) 'Tunnel routes exist'
$report | Select-Object DestinationPrefix,NextHop,RouteMetric | Format-Table
foreach ($url in @($InternalUrl, $SecondUrl)) {
    if (!$url) {continue}
    $uri = [Uri]$url
    if (!$uri.IsAbsoluteUri -or $uri.Scheme -ne 'https' -or $uri.UserInfo) { throw 'Supply an HTTPS URL without credentials.' }
    $ips = @(Resolve-DnsName $uri.DnsSafeHost -Type A -DnsOnly | Where-Object IPAddress)
    Check ($ips.Count -gt 0) "Internal DNS for $($uri.DnsSafeHost)"
    foreach ($ip in $ips) {
        $route = Find-NetRoute -RemoteIPAddress $ip.IPAddress
        Check ($route.InterfaceIndex -contains $nic.ifIndex) 'Internal IP uses LanBridge'
    }
    $code = & "$env:SystemRoot\System32\curl.exe" --silent --show-error --noproxy '*' --ipv4 --max-time 15 -o NUL --write-out '%{http_code}' -- $uri.AbsoluteUri
    Check ($LASTEXITCODE -eq 0 -and ($code -match '^[23]\d\d$|^40[13]$')) "HTTPS response from $($uri.DnsSafeHost)"
}
Read-Host 'Confirm local web access and messaging. Disconnect in the GUI, then press Enter'
Check (!(Adapter) -and !(OwnedRules)) 'Adapter and owned DNS rules removed'
Check ((Defaults) -eq $routes -and (Resolvers) -eq $dns) 'Default routes and local DNS preserved'
