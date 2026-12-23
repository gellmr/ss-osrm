[CmdletBinding()]
param(
    [switch]$Def
)

$ErrorActionPreference = 'Stop'

$Maps = @{
    Def = @{
        BaseUrl  = 'https://download.geofabrik.de/australia-oceania/australia'
        FileName = 'western-australia-latest.osm.pbf'
        Tag      = 'Def-WA.osm.pbf'
        Desc     = 'Western Australia extract (~112 MB)'
    }
}

$WorkDir    = $PSScriptRoot
$TempDir    = Join-Path $WorkDir 'temp'
$TargetFile = Join-Path $WorkDir 'target.md'

function Show-Usage {
    Write-Host "Usage:" -ForegroundColor Yellow
    Write-Host "  ./get-wa.ps1 -Def    Download the Western Australia map (~112 MB)"
    Write-Host ""
    Write-Host "Source: https://download.geofabrik.de/australia-oceania/australia/western-australia/" -ForegroundColor Cyan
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
$rawLength = $head.Headers['Content-Length']
if ($rawLength -is [System.Array]) { $rawLength = $rawLength[0] }
$remoteLength = if ($rawLength) { [int64]$rawLength } else { -1 }

$rawLastMod = $head.Headers['Last-Modified']
if ($rawLastMod -is [System.Array]) { $rawLastMod = $rawLastMod[0] }
$remoteLastModified = if ($rawLastMod) { [datetimeoffset]::Parse($rawLastMod).UtcDateTime } else { [datetime]::MinValue }

if ($remoteLength -gt 0 -and $remoteLastModified -ne [datetime]::MinValue) {
    $existingMatch = Get-ChildItem -Path $WorkDir -Filter "*-$($selected.Tag)" -File |
        Where-Object { $_.Length -eq $remoteLength -and $_.LastWriteTimeUtc -eq $remoteLastModified } |
        Select-Object -First 1

    if ($existingMatch) {
        Write-Host "Already up to date: $($existingMatch.Name)" -ForegroundColor Green
        Set-Content -LiteralPath $TargetFile -Value $existingMatch.Name -NoNewline -Encoding UTF8
        Write-Host "Updated target.md -> $($existingMatch.Name)" -ForegroundColor Cyan
        exit 0
    }
}

# 2. Download to temp folder, calculate 8-char hash, rename, and move to root
$tempDownloadPath = Join-Path $TempDir "$($selected.FileName).download"
$tempHashedPath   = $null

try {
    $sizeLabel = if ($remoteLength -gt 0) { "~$([math]::Round($remoteLength / 1MB, 1)) MB" } else { "size unknown" }
    Write-Host "Downloading $($selected.FileName) ($sizeLabel) from $($selected.BaseUrl)..." -ForegroundColor Cyan
    $ProgressPreference = 'SilentlyContinue'
    Invoke-WebRequest -Uri $fileUrl -OutFile $tempDownloadPath -UseBasicParsing

    $actualHash    = (Get-FileHash -LiteralPath $tempDownloadPath -Algorithm MD5).Hash.ToLower()
    $shortHash     = $actualHash.Substring(0, 8)
    $finalFileName = "$shortHash-$($selected.Tag)"

    $tempHashedPath = Join-Path $TempDir $finalFileName
    $finalPath      = Join-Path $WorkDir $finalFileName

    Move-Item -LiteralPath $tempDownloadPath -Destination $tempHashedPath -Force
    Move-Item -LiteralPath $tempHashedPath -Destination $finalPath -Force

    if ($remoteLastModified -ne [datetime]::MinValue) {
        (Get-Item -LiteralPath $finalPath).LastWriteTimeUtc = $remoteLastModified
    }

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
