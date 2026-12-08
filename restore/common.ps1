$ErrorActionPreference = 'Stop'

$script:RestoreDir = $PSScriptRoot
$script:BackupDir = if ($env:BACKUP_DIR) {
    $env:BACKUP_DIR
} else {
    Join-Path (Split-Path -Parent $PSScriptRoot) 'backup'
}
$script:StockImage = Join-Path $PSScriptRoot 'stock.img'
$script:StockMd5File = Join-Path $PSScriptRoot 'stock.img.md5'
$script:StockSize = 235929600
$script:Sources = @(
    @{ Name = 'mtd23_rootfs.bin';   Size = 83886080 },
    @{ Name = 'mtd24_rootfs_1.bin'; Size = 83886080 },
    @{ Name = 'mtd25_customfs.bin'; Size = 68157440 }
)

function Get-Md5 {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm MD5).Hash.ToLower()
}

function Write-StockMd5File {
    param([string]$Md5)
    "$Md5  stock.img" | Set-Content -LiteralPath $script:StockMd5File -Encoding ascii
}

function Build-StockImage {
    if (Test-Path -LiteralPath $script:StockImage) {
        $fi = Get-Item -LiteralPath $script:StockImage
        if ($fi.Length -eq $script:StockSize) {
            $md5 = Get-Md5 $script:StockImage
            if (Test-Path -LiteralPath $script:StockMd5File) {
                $expected = (Get-Content -LiteralPath $script:StockMd5File -TotalCount 1).Split(' ')[0]
                if ($expected -and $expected -ne $md5) {
                    Write-Host "stock.img MD5 does not match stock.img.md5; rebuilding"
                } else {
                    Write-StockMd5File $md5
                    Write-Host "stock.img already built and verified ($md5)"
                    return $md5
                }
            } else {
                Write-StockMd5File $md5
                Write-Host "stock.img already built ($md5)"
                return $md5
            }
        } else {
            Write-Host "stock.img size mismatch ($($fi.Length)); rebuilding"
        }
    }

    foreach ($s in $script:Sources) {
        $p = Join-Path $script:BackupDir $s.Name
        if (-not (Test-Path -LiteralPath $p)) {
            throw "Missing backup file: $p`nSet BACKUP_DIR to the folder that contains your stock partition dumps."
        }
        $len = (Get-Item -LiteralPath $p).Length
        if ($len -ne $s.Size) {
            throw "Backup file size mismatch: $p`n  expected $($s.Size)`n  got      $len"
        }
    }

    Write-Host "Building stock.img from the three stock partitions..."
    $out = [IO.File]::Create($script:StockImage)
    try {
        foreach ($s in $script:Sources) {
            $in = [IO.File]::OpenRead((Join-Path $script:BackupDir $s.Name))
            try { $in.CopyTo($out) } finally { $in.Close() }
        }
    } finally {
        $out.Close()
    }

    $fi = Get-Item -LiteralPath $script:StockImage
    if ($fi.Length -ne $script:StockSize) {
        throw "stock.img size is wrong: $($fi.Length) bytes"
    }
    $md5 = Get-Md5 $script:StockImage
    Write-StockMd5File $md5
    Write-Host "stock.img built and verified ($md5)"
    return $md5
}

function Get-LanIp {
    $ip = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -like '192.168.1.*' } |
        Select-Object -First 1 -ExpandProperty IPAddress
    if (-not $ip) {
        $ip = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
            Select-Object -First 1 -ExpandProperty IPAddress
    }
    return $ip
}

function Invoke-RouterSsh {
    param(
        [string]$Command = 'echo ok',
        [int]$Timeout = 4,
        [string]$RouterIp = '192.168.1.1'
    )
    $sshArgs = @(
        '-o', 'BatchMode=yes',
        '-o', "ConnectTimeout=$Timeout",
        '-o', 'StrictHostKeyChecking=no',
        '-o', 'UserKnownHostsFile=NUL',
        '-o', 'LogLevel=ERROR'
    )
    if ($env:IDU_SSH_KEY) {
        $sshArgs += @('-i', $env:IDU_SSH_KEY, '-o', 'IdentitiesOnly=yes')
    } else {
        $defaultKey = Join-Path $HOME '.ssh\idu_rsa'
        if (Test-Path -LiteralPath $defaultKey) {
            $sshArgs += @('-i', $defaultKey, '-o', 'IdentitiesOnly=yes')
        }
    }
    $sshArgs += @("root@$RouterIp", $Command)
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & ssh @sshArgs 2>&1
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $old
    }
    $lines = @($out | ForEach-Object { "$_" } | Where-Object { $_ -notmatch '^Warning: Permanently added' })
    return [pscustomobject]@{
        Output   = ($lines -join "`n")
        ExitCode = $code
    }
}

function Test-RouterSsh {
    param(
        [string]$Command = 'echo ok',
        [int]$Timeout = 4,
        [string]$RouterIp = '192.168.1.1'
    )
    $r = Invoke-RouterSsh -Command $Command -Timeout $Timeout -RouterIp $RouterIp
    if ($r.ExitCode -ne 0) { return $null }
    return $r.Output
}
