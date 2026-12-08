. (Join-Path $PSScriptRoot 'common.ps1')

$md5 = Build-StockImage

$installedCandidates = @('192.168.31.1', '192.168.1.1')
$recoveryIp = '192.168.1.1'
$port = 8000

function Get-LaptopIpInSubnet {
    param([string]$Prefix)
    return Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -like "$Prefix.*" } |
        Select-Object -First 1 -ExpandProperty IPAddress
}

Write-Host ''
Write-Host '=== Jio stock restore ==='
Write-Host ''

# The installed OpenWrt LAN is 192.168.31.1 here, but a default install can be
# 192.168.1.1. The RAM recovery system always uses 192.168.1.1.
$mode = $null
$triggerIp = $null

foreach ($ip in $installedCandidates) {
    $r = Invoke-RouterSsh -RouterIp $ip -Timeout 4 -Command `
        'cat /proc/cmdline 2>/dev/null; test -x /usr/sbin/restore-stock && echo HAS_RESTORE || echo NO_RESTORE'
    if ($r.ExitCode -ne 0) { continue }

    $isRecovery = ($r.Output -notmatch 'root=')
    $hasTool = ($r.Output -match 'HAS_RESTORE')

    if ($hasTool -and -not $isRecovery) {
        $mode = 'installed'
        $triggerIp = $ip
        break
    }
    if ($ip -eq '192.168.31.1' -and -not $hasTool -and -not $isRecovery) {
        $mode = 'stock'
        break
    }
    if ($ip -eq $recoveryIp -and $isRecovery) {
        $mode = 'recovery'
        break
    }
}

switch ($mode) {
    'stock' {
        Write-Host 'The router is already running the stock Jio firmware at 192.168.31.1.'
        Write-Host 'There is nothing to restore.'
        exit 0
    }
    'installed' {
        Write-Host "Installed OpenWrt found at $triggerIp."
        Write-Host 'This will reboot it into the built-in recovery system and write the stock image.'
    }
    'recovery' {
        Write-Host "The RAM recovery system is already running at $recoveryIp."
        Write-Host 'This will write the stock image now.'
    }
    default {
        Write-Host 'Router not reachable at 192.168.31.1 or 192.168.1.1.'
        Write-Host 'If it is already stock (192.168.31.1), there is nothing to restore.'
        Write-Host 'If OpenWrt is installed but SSH is down, use UART/TFTP instead.'
        exit 1
    }
}

Write-Host ''
$answer = Read-Host 'Type RESTORE to continue'
if ($answer -ne 'RESTORE') {
    Write-Host 'Cancelled.'
    exit 0
}

if (-not (Get-Command python -ErrorAction SilentlyContinue)) {
    throw 'python was not found in PATH. Install Python or start your own HTTP server.'
}

Write-Host 'Starting HTTP server...'
$server = Start-Process python -ArgumentList '-m', 'http.server', $port, '--bind', '0.0.0.0' `
    -WorkingDirectory $PSScriptRoot -PassThru -WindowStyle Hidden
Start-Sleep -Seconds 1
if ($server.HasExited) {
    throw "HTTP server failed to start. Is port $port already in use?"
}

if ($mode -eq 'installed') {
    Write-Host "Entering recovery from $triggerIp ..."
    $r = Invoke-RouterSsh -RouterIp $triggerIp -Command 'restore-stock' -Timeout 15
    Write-Host $r.Output
    if ($r.Output -match 'ERROR|not found|No such file') {
        Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue
        Write-Host ''
        Write-Host 'Could not enter recovery. The recovery volume may not be installed.'
        exit 1
    }
}

Write-Host ''
Write-Host 'Waiting for the recovery system...'
$deadline = (Get-Date).AddMinutes(5)
$ready = $false
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Seconds 3
    $c = Test-RouterSsh -RouterIp $recoveryIp -Command 'cat /proc/cmdline'
    if ($null -eq $c -or $c -match 'root=') { continue }
    $size = Test-RouterSsh -RouterIp $recoveryIp -Command 'cat /sys/class/mtd/mtd23/size'
    if ($null -ne $size -and $size.Trim() -eq '235929600') {
        $ready = $true
        break
    }
}

if (-not $ready) {
    Write-Host 'Recovery did not come up in time.'
    Write-Host 'Check the router LEDs, or use UART/TFTP.'
    if ($server) { Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue }
    exit 1
}

# The PC changes from the installed LAN (192.168.31.x) to the recovery LAN
# (192.168.1.x). Wait for that address and build the URL from it; the address
# captured before the reboot would no longer be reachable.
Write-Host 'Waiting for this PC to get a 192.168.1.x address...'
$ip = $null
$deadline = (Get-Date).AddMinutes(2)
while ((Get-Date) -lt $deadline) {
    $ip = Get-LaptopIpInSubnet '192.168.1'
    if ($ip) { break }
    Start-Sleep -Seconds 2
}

if (-not $ip) {
    if ($server) { Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue }
    Write-Host ''
    Write-Host 'Recovery is up, but this PC did not get a 192.168.1.x address.'
    Write-Host 'Run "ipconfig /renew" or unplug/replug the Ethernet cable, then run this script again.'
    exit 1
}

$base = "http://${ip}:${port}"
Write-Host "Recovery is up. Using this PC at $ip."
Write-Host 'Writing the stock image (this takes several minutes)...'
Write-Host ''
$remote = "wget -O /tmp/restore.sh ${base}/restore.sh && SERVER=${ip}:${port} STOCK_MD5=${md5} sh /tmp/restore.sh"
$r = Invoke-RouterSsh -RouterIp $recoveryIp -Command $remote -Timeout 10
Write-Host $r.Output
$ok = ($r.Output -match 'STOCK_RESTORE_OK')

if ($server) { Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue }

Write-Host ''
if (-not $ok) {
    Write-Host "Restore did not report success (SSH exit $($r.ExitCode))."
    Write-Host 'If it stopped before writing, the router is still in recovery and you can retry.'
    Write-Host 'If it stopped after writing, do NOT power off; run the restore again.'
    exit 1
}

Write-Host 'Restore finished. The router is rebooting to stock.'
Write-Host 'Stock address: http://192.168.31.1'
Write-Host 'If this PC still has a 192.168.1.x address, run "ipconfig /renew" or replug Ethernet.'
