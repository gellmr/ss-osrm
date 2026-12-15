[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

$ProjectId = "ss-osrm"
$Region    = if ($env:GCP_REGION) { $env:GCP_REGION } else { "australia-southeast1" }
$RepoName  = "ss-osrm-repo"
$ServiceName = "ss-osrm"

$RootDir   = Split-Path -Path $PSScriptRoot -Parent
$BbikeDir  = Join-Path $RootDir "bbbike"
$DataDir   = Join-Path $RootDir "data"
$TargetMd  = Join-Path $BbikeDir "target.md"

Write-Host "=== Redeploying OSRM Service ($ServiceName) ===" -ForegroundColor Green

# 0. Ensure environment variables are loaded into session
if (-not $env:WAREHOUSE_LAT -or -not $env:WAREHOUSE_LNG -or -not $env:WAREHOUSE_ADDRESS) {
    $loadSecretsPath = $env:LOAD_SECRETS_PATH
    if (Test-Path $loadSecretsPath) {
        Write-Host "Loading environment variables from $loadSecretsPath..." -ForegroundColor Cyan
        . $loadSecretsPath
    }
}

if (-not $env:WAREHOUSE_LAT -or -not $env:WAREHOUSE_LNG -or -not $env:WAREHOUSE_ADDRESS) {
    Write-Error "WAREHOUSE_LAT, WAREHOUSE_LNG, and WAREHOUSE_ADDRESS session environment variables must be set."
    exit 1
}

# 1. Verify GCP project alignment
$oldEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$currentProject = (gcloud config get-value project 2>$null).Trim()
$ErrorActionPreference = $oldEap

if ($currentProject -ne $ProjectId) {
    Write-Error "Current GCP project is '$currentProject'. Expected '$ProjectId'. Run 'gcloud config set project $ProjectId'."
    exit 1
}

# 2. Check OSRM target map file
if (-not (Test-Path $TargetMd)) {
    Write-Error "Target map descriptor not found at $TargetMd. Run ./bbbike/get.ps1 -Def first."
    exit 1
}

$mapFileName = (Get-Content $TargetMd -Raw).Trim()
$mapFilePath = Join-Path $BbikeDir $mapFileName

if (-not (Test-Path $mapFilePath)) {
    Write-Error "Target map file '$mapFileName' not found at $mapFilePath. Run ./bbbike/get.ps1 -Def first."
    exit 1
}

Write-Host "Target map file identified: $mapFileName" -ForegroundColor Cyan

# 3. Process OSRM graph files via Docker (osrm-extract & osrm-contract)
New-Item -ItemType Directory -Path $DataDir -Force | Out-Null

$mapBaseName = [System.IO.Path]::GetFileNameWithoutExtension($mapFileName)

Write-Host "Running osrm-extract against $mapFileName..." -ForegroundColor Cyan
docker run --rm `
    -v "${BbikeDir}:/input" `
    -v "${DataDir}:/data" `
    ghcr.io/project-osrm/osrm-backend:v5.27.1 `
    osrm-extract -p /opt/car.lua "/input/$mapFileName"

Write-Host "Running osrm-contract against generated graph..." -ForegroundColor Cyan
docker run --rm `
    -v "${DataDir}:/data" `
    ghcr.io/project-osrm/osrm-backend:v5.27.1 `
    osrm-contract "/data/${mapBaseName}.osrm"

# 4. Build Docker container image
$imageUri = "${Region}-docker.pkg.dev/${ProjectId}/${RepoName}/${ServiceName}:latest"

Write-Host "Building Docker image: $imageUri..." -ForegroundColor Cyan
docker build -t $imageUri -f "$RootDir\Dockerfile" "$RootDir"

# 5. Authenticate docker with Artifact Registry & push image
Write-Host "Configuring docker authentication for $Region-docker.pkg.dev..." -ForegroundColor Cyan
$ErrorActionPreference = 'Continue'
gcloud auth configure-docker "${Region}-docker.pkg.dev" --quiet 2>$null
$ErrorActionPreference = $oldEap

Write-Host "Pushing container image to Artifact Registry..." -ForegroundColor Cyan
docker push $imageUri

# 6. Construct container environment variables dynamically from PowerShell session
$envVars = "WAREHOUSE_ADDRESS=$env:WAREHOUSE_ADDRESS,WAREHOUSE_LAT=$env:WAREHOUSE_LAT,WAREHOUSE_LNG=$env:WAREHOUSE_LNG"
if ($env:GEOAPIFY_API_KEY) {
    $envVars += ",GEOAPIFY_API_KEY=$env:GEOAPIFY_API_KEY"
}

# 7. Deploy container to Cloud Run
Write-Host "Deploying container image to Cloud Run service '$ServiceName'..." -ForegroundColor Cyan
$ErrorActionPreference = 'Continue'
gcloud run deploy $ServiceName `
    --image=$imageUri `
    --platform=managed `
    --region=$Region `
    --min-instances=0 `
    --port=8080 `
    --no-allow-unauthenticated `
    --set-env-vars="$envVars" `
    --project=$ProjectId
$ErrorActionPreference = $oldEap

# 8. Grant roles/run.invoker to active authenticated gcloud user
$ErrorActionPreference = 'Continue'
$activeUser = (gcloud config get-value account 2>$null).Trim()
if ($activeUser) {
    Write-Host "Granting 'roles/run.invoker' to local user ($activeUser)..." -ForegroundColor Cyan
    gcloud run services add-iam-policy-binding $ServiceName `
        --region=$Region `
        --member="user:$activeUser" `
        --role="roles/run.invoker" `
        --project=$ProjectId 2>$null
}

$serviceUrl = (gcloud run services describe $ServiceName --platform=managed --region=$Region --project=$ProjectId --format="value(status.url)" 2>$null).Trim()
$ErrorActionPreference = $oldEap

Write-Host ""
Write-Host "=== Redeploy Complete ===" -ForegroundColor Green
Write-Host "Service URL: $serviceUrl" -ForegroundColor Yellow


