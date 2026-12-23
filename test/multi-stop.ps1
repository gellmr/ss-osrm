[CmdletBinding()]
param(
    [string]$ServiceUrl
)

$ErrorActionPreference = 'Stop'

if (-not $env:GEOAPIFY_API_KEY -or -not $env:WAREHOUSE_LAT) {
    Write-Host "Warning: Session environment variables are not loaded. Did you forget to run load-secrets.ps1?" -ForegroundColor Yellow
    return
}

if (-not $ServiceUrl) {
    $ServiceUrl = $env:OSRM_SERVICE_URL
}
if (-not $ServiceUrl) {
    Write-Host "Fetching service URL from GCP Cloud Run..." -ForegroundColor Cyan
    $ServiceUrl = (cmd.exe /c "gcloud run services describe ss-osrm --platform=managed --region=australia-southeast1 --project=ss-osrm --format=`"value(status.url)`" 2>NUL")
}
if (-not $ServiceUrl) {
    Write-Error "Could not determine OSRM service URL. Pass -ServiceUrl or set `$env:OSRM_SERVICE_URL."
    exit 1
}

if (-not $env:WAREHOUSE_LAT -or -not $env:WAREHOUSE_LNG) {
    $loadSecretsPath = $env:LOAD_SECRETS_PATH
    if (Test-Path $loadSecretsPath) {
        Write-Host "Loading environment variables from $loadSecretsPath..." -ForegroundColor Cyan
        . $loadSecretsPath
    }
}

try {
    $whLat = [double]$env:WAREHOUSE_LAT
    $whLng = [double]$env:WAREHOUSE_LNG
}
catch {
    throw "WAREHOUSE_LAT ('$env:WAREHOUSE_LAT') and WAREHOUSE_LNG ('$env:WAREHOUSE_LNG') must be valid numeric coordinates."
}

$ServiceUrl = $ServiceUrl.TrimEnd('/')
$endpoint = "$ServiceUrl/multi-stop"

Write-Host "=== OSRM Service Test: /multi-stop ===" -ForegroundColor Yellow
Write-Host "Target Endpoint: $endpoint" -ForegroundColor DarkGray

$payload = @{
    warehouse = @{
        lat = $whLat
        lng = $whLng
    }
    stops = @(
        @{
            id = "STOP-FREMANTLE"
            location = @{ lat = -32.0569; lng = 115.7439 }
        },
        @{
            id = "STOP-SCARBOROUGH"
            location = @{ lat = -31.8938; lng = 115.7570 }
        },
        @{
            id = "STOP-CANNINGTON"
            location = @{ lat = -32.0169; lng = 115.9347 }
        }
    )
} | ConvertTo-Json -Depth 5

Write-Host "Request Payload:" -ForegroundColor DarkGray
Write-Host $payload

Write-Host "Obtaining OIDC ID token via gcloud..." -ForegroundColor Cyan
$idToken = (cmd.exe /c "gcloud auth print-identity-token 2>NUL")
if (-not $idToken) {
    Write-Error "Failed to retrieve gcloud identity token."
    exit 1
}

$headers = @{
    "Authorization" = "Bearer $idToken"
}

try {
    $response = Invoke-RestMethod -Uri $endpoint -Method Post -Headers $headers -Body $payload -ContentType "application/json"
    $jsonOutput = $response | ConvertTo-Json -Depth 5
    Write-Host "HTTP Status: 200 OK" -ForegroundColor Green
    Write-Host "Response Payload:" -ForegroundColor DarkGray
    Write-Host $jsonOutput

    $hasStopIds = $response.ordered_stops | Where-Object { $_.stop_id -ne $null }
    if ($response.total_distance_km -gt 0 -and $response.ordered_stops.Count -gt 0 -and $hasStopIds.Count -gt 0) {
        Write-Host "[PASS] Multi-stop delivery dispatch route generated with $($hasStopIds.Count) stop IDs! Total distance: $($response.total_distance_km) km, Duration: $($response.total_duration_minutes) mins." -ForegroundColor Green
    } else {
        Write-Host "[FAIL] Multi-stop route response returned empty or invalid data." -ForegroundColor Red
        exit 1
    }
} catch {
    Write-Host "[FAIL] Request failed: $_" -ForegroundColor Red
    exit 1
}
