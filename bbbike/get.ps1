[CmdletBinding()]
param(
    [switch]$Def
)

$ErrorActionPreference = 'Stop'

# Map definitions (easy to extend later with -Small, -Med, etc.)
$Maps = @{
    Def = @{
        BaseUrl  = 'https://download.bbbike.org/osm/bbbike/Perth'
        FileName = 'Perth.osm.pbf'
        Tag      = 'Def-Perth.osm.pbf'
        Desc     = 'Default Perth metro extract (~37 MB)'
    }
}

$WorkDir    = $PSScriptRoot
$TempDir    = Join-Path $WorkDir 'temp'
$TargetFile = Join-Path $WorkDir 'target.md'

function Show-Usage {
    Write-Host "Usage:" -ForegroundColor Yellow
    Write-Host "  ./get.ps1 -Def    Download the default Perth map (~37 MB)"
    Write-Host ""
    Write-Host "Source: https://download.bbbike.org/osm/bbbike/Perth/" -ForegroundColor Cyan
}

if (-not $Def) {
    Show-Usage
    exit 0
}

$selected = $Maps['Def']
$fileUrl  = "$($selected.BaseUrl)/$($selected.FileName)"

New-Item -ItemType Directory -Path $TempDir -Force | Out-Null

# 1. Check remote metadata via HTTP HEAD so we can skip downloading if unchanged
$head = Invoke-WebRequest -Uri $fileUrl -Method Head -UseBasicParsing
$remoteLength       = [int64]$head.Headers['Content-Length']
$remoteLastModified = [datetimeoffset]::Parse($head.Headers['Last-Modified']).UtcDateTime

# If an existing *-Def-Perth.osm.pbf matches the exact size and UTC timestamp, reuse it
$existingMatch = Get-ChildItem -Path $WorkDir -Filter "*-$($selected.Tag)" -File |
    Where-Object { $_.Length -eq $remoteLength -and $_.LastWriteTimeUtc -eq $remoteLastModified } |
    Select-Object -First 1

if ($existingMatch) {
    Write-Host "Already up to date: $($existingMatch.Name)" -ForegroundColor Green
    Set-Content -LiteralPath $TargetFile -Value $existingMatch.Name -NoNewline -Encoding UTF8
    Write-Host "Updated target.md -> $($existingMatch.Name)" -ForegroundColor Cyan
    exit 0
}

# 2. Download to temp folder, calculate 8-char hash, rename, and move to root
$tempDownloadPath = Join-Path $TempDir "$($selected.FileName).download"
$tempHashedPath   = $null

try {
    Write-Host "Downloading $($selected.FileName) (~$([math]::Round($remoteLength / 1MB, 1)) MB) from $($selected.BaseUrl)..." -ForegroundColor Cyan
    $ProgressPreference = 'SilentlyContinue'
    Invoke-WebRequest -Uri $fileUrl -OutFile $tempDownloadPath -UseBasicParsing

    # Calculate MD5 hash and take first 8 lowercase hex characters
    $actualHash    = (Get-FileHash -LiteralPath $tempDownloadPath -Algorithm MD5).Hash.ToLower()
    $shortHash     = $actualHash.Substring(0, 8)
    $finalFileName = "$shortHash-$($selected.Tag)"

    $tempHashedPath = Join-Path $TempDir $finalFileName
    $finalPath      = Join-Path $WorkDir $finalFileName

    # Rename inside temp, then move out of temp to root (overwriting if present)
    Move-Item -LiteralPath $tempDownloadPath -Destination $tempHashedPath -Force
    Move-Item -LiteralPath $tempHashedPath -Destination $finalPath -Force

    # Sync remote Last-Modified timestamp so subsequent runs skip downloading
    (Get-Item -LiteralPath $finalPath).LastWriteTimeUtc = $remoteLastModified

    # Recreate target.md with the single-line filename
    Set-Content -LiteralPath $TargetFile -Value $finalFileName -NoNewline -Encoding UTF8

    Write-Host "Saved:  $finalPath" -ForegroundColor Green
    Write-Host "Target: $TargetFile -> $finalFileName" -ForegroundColor Cyan
}
finally {
    if (Test-Path -LiteralPath $tempDownloadPath) {
        Remove-Item -LiteralPath $tempDownloadPath -Force -ErrorAction SilentlyContinue
    }
    if ($tempHashedPath -and (Test-Path -LiteralPath $tempHashedPath)) {
        Remove-Item -LiteralPath $tempHashedPath -Force -ErrorAction SilentlyContinue
    }
}
