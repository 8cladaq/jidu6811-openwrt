. (Join-Path $PSScriptRoot 'common.ps1')

$md5 = Build-StockImage

$ip = Get-LanIp
if (-not $ip) {
    throw 'No LAN IPv4 address found. Connect the laptop to the router LAN port.'
}

$port = 8000
$base = "http://${ip}:${port}"

Write-Host ''
Write-Host '=== Jio stock restore ==='
Write-Host "Laptop server: $base"
Write-Host ''

$probe = Invoke-RouterSsh -Command 'cat /proc/cmdline' -Timeout 5
if ($probe.ExitCode -ne 0) {
    Write-Host 'Router not reachable at 192.168.1.1.'
    Write-Host 'If it is already stock (192.168.31.1), there is nothing to restore.'
    Write-Host 'If OpenWrt is installed but SSH is down, use UART/TFTP instead.'
    exit 1
}

$cmdline = $probe.Output
$inRecovery = ($cmdline -notmatch 'root=')

if (-not $inRecovery) {
    Write-Host 'Router is running installed OpenWrt.'
    Write-Host 'This will reboot it into the built-in recovery system and write the stock image.'
} else {
    Write-Host 'Router is already running the recovery system.'
    Write-Host 'This will write the stock image now.'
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

if (-not $inRecovery) {
    Write-Host 'Entering recovery...'
    $r = Invoke-RouterSsh -Command 'restore-stock' -Timeout 10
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
    $c = Test-RouterSsh -Command 'cat /proc/cmdline'
    if ($null -eq $c -or $c -match 'root=') { continue }
    $size = Test-RouterSsh -Command 'cat /sys/class/mtd/mtd23/size'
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

Write-Host 'Recovery is up. Writing the stock image (this takes several minutes)...'
Write-Host ''
$remote = "wget -O /tmp/restore.sh ${base}/restore.sh && SERVER=${ip}:${port} STOCK_MD5=${md5} sh /tmp/restore.sh"
$r = Invoke-RouterSsh -Command $remote -Timeout 10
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
Write-Host 'The laptop will get a 192.168.31.x address after the reboot.'
