. (Join-Path $PSScriptRoot 'common.ps1')

$md5 = Build-StockImage

$ip = Get-LanIp
if (-not $ip) {
    throw 'No LAN IPv4 address found. Connect the laptop to the router LAN port.'
}

Write-Host ''
Write-Host '=== Stock image server ==='
Write-Host "Folder: $PSScriptRoot"
Write-Host "Image:  http://${ip}:8000/stock.img"
Write-Host "MD5:    $md5"
Write-Host ''
Write-Host 'On the installed OpenWrt, run:'
Write-Host '  restore-stock'
Write-Host ''
Write-Host 'When the recovery system is up, run:'
Write-Host "  wget -O /tmp/restore.sh http://${ip}:8000/restore.sh && SERVER=${ip}:8000 STOCK_MD5=${md5} sh /tmp/restore.sh"
Write-Host ''
Write-Host 'Press Ctrl+C to stop the server.'
Write-Host ''

python -m http.server 8000 --bind 0.0.0.0
