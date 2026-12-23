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
$endpoint = "$ServiceUrl/all-inside"

Write-Host "=== OSRM Service Test: /all-inside ===" -ForegroundColor Yellow
Write-Host "Target Endpoint: $endpoint" -ForegroundColor DarkGray

$payload = @{
    max_distance_meters = 2000.0
    locations = @(
        @{ lat = $whLat;     lng = $whLng },      # Warehouse location
        @{ lat = -31.953512; lng = 115.857048 },  # Perth CBD ~ a known in-bounds road point.
        @{ lat = -32.500000; lng = 114.000000 }   # A coordinate out in the Indian Ocean off the WA coast, deliberately falls outside the road-snap radius / map coverage to test that all_inside comes back false.
    )
} | ConvertTo-Json -Depth 4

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

    if ($response.results.Count -eq 3 -and $response.all_inside -eq $false) {
        Write-Host "[PASS] Map coverage check evaluated correctly! all_inside = false (as ocean coordinate is outside map bounds)." -ForegroundColor Green
    } else {
        Write-Host "[FAIL] All-inside check returned unexpected result." -ForegroundColor Red
        exit 1
    }
} catch {
    Write-Host "[FAIL] Request failed: $_" -ForegroundColor Red
    exit 1
}
