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

$ServiceUrl = $ServiceUrl.TrimEnd('/')
$endpoint = "$ServiceUrl/health"

Write-Host "=== OSRM Service Test: /health ===" -ForegroundColor Yellow
Write-Host "Target Endpoint: $endpoint" -ForegroundColor DarkGray

Write-Host "Obtaining OIDC ID token via gcloud..." -ForegroundColor Cyan
$idToken = (cmd.exe /c "gcloud auth print-identity-token 2>NUL")
if (-not $idToken) {
    Write-Error "Failed to retrieve gcloud identity token. Ensure you are authenticated with 'gcloud auth login'."
    exit 1
}

$headers = @{
    "Authorization" = "Bearer $idToken"
}

try {
    $response = Invoke-RestMethod -Uri $endpoint -Method Get -Headers $headers -ContentType "application/json"
    $jsonOutput = $response | ConvertTo-Json -Depth 5
    Write-Host "HTTP Status: 200 OK" -ForegroundColor Green
    Write-Host "Response Payload:" -ForegroundColor DarkGray
    Write-Host $jsonOutput

    if ($response.status -eq "ok" -and $response.osrm_connected -eq $true) {
        Write-Host "[PASS] Health check succeeded. OSRM engine is connected." -ForegroundColor Green
    } else {
        Write-Host "[FAIL] Service responded but OSRM engine reported degraded state." -ForegroundColor Red
        exit 1
    }
} catch {
    Write-Host "[FAIL] Request failed: $_" -ForegroundColor Red
    exit 1
}
