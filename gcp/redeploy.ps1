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

# 3. Submit build job to GCP Cloud Build (processes OSRM graph & builds container image)
$mapBaseName = [System.IO.Path]::GetFileNameWithoutExtension($mapFileName)
$imageUri    = "${Region}-docker.pkg.dev/${ProjectId}/${RepoName}/${ServiceName}:latest"

Write-Host "Submitting build to GCP Cloud Build..." -ForegroundColor Cyan
$oldEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
gcloud builds submit "$RootDir" `
    --config="$RootDir\gcp\cloudbuild.yaml" `
    --substitutions="_MAP_FILE=$mapFileName,_MAP_BASE_NAME=$mapBaseName,_IMAGE_URI=$imageUri" `
    --project=$ProjectId
$ErrorActionPreference = $oldEap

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


