[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

$ProjectId = "ss-osrm"
$Region    = if ($env:GCP_REGION) { $env:GCP_REGION } else { "australia-southeast1" }
$RepoName  = "ss-osrm-repo"
$ServiceName = "ss-osrm"

$RootDir   = Split-Path -Path $PSScriptRoot -Parent
$MapDir    = Join-Path $RootDir "western-australia-latest"
$DataDir   = Join-Path $RootDir "data"
$TargetMd  = Join-Path $MapDir "target.md"

Write-Host "=== Redeploying OSRM Service ($ServiceName) ===" -ForegroundColor Green

# 0. Ensure environment variables are loaded into session
if (-not $env:WAREHOUSE_LAT -or -not $env:WAREHOUSE_LNG -or -not $env:WAREHOUSE_ADDRESS) {
    $loadSecretsPath = if ($env:LOAD_SECRETS_PATH) { $env:LOAD_SECRETS_PATH } else { "C:\sensitive\ss-osrm\load-secrets.ps1" }
    if ($loadSecretsPath -and (Test-Path $loadSecretsPath)) {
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

# Ensure gcloud is pointing to the right project
Write-Host "`nSetting active GCP project to $ProjectId..."
gcloud config set project $ProjectId --quiet 2>$null | Out-Null

$currentProject = (gcloud config get-value project 2>$null).Trim()
$ErrorActionPreference = $oldEap

if ($currentProject -ne $ProjectId) {
    Write-Error "Current GCP project is '$currentProject'. Expected '$ProjectId'. Run 'gcloud config set project $ProjectId'."
    exit 1
}

# 2. Check OSRM target map file
if (-not (Test-Path $TargetMd)) {
    Write-Error "Target map descriptor not found at $TargetMd. Run ./western-australia-latest/get.ps1 -Def first."
    exit 1
}

$mapFileName = (Get-Content $TargetMd -Raw).Trim()
$mapFilePath = Join-Path $MapDir $mapFileName

if (-not (Test-Path $mapFilePath)) {
    Write-Error "Target map file '$mapFileName' not found at $mapFilePath. Run ./western-australia-latest/get.ps1 -Def first."
    exit 1
}

Write-Host "Target map file identified: $mapFileName" -ForegroundColor Cyan

# 3. Submit build job to GCP Cloud Build (processes OSRM graph & builds container image)
$imageUri = "${Region}-docker.pkg.dev/${ProjectId}/${RepoName}/${ServiceName}:latest"

Write-Host "Submitting build to GCP Cloud Build..." -ForegroundColor Cyan
$oldEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
gcloud builds submit "$RootDir" `
    --config="$RootDir\gcp\cloudbuild.yaml" `
    --substitutions="_MAP_DIR=western-australia-latest,_MAP_FILE=$mapFileName,_IMAGE_URI=$imageUri" `
    --project=$ProjectId

if ($LASTEXITCODE -ne 0) {
    $ErrorActionPreference = $oldEap
    Write-Error "GCP Cloud Build failed!"
    exit 1
}
$ErrorActionPreference = $oldEap

# 4. Construct temporary env.yaml file to pass environment variables safely to gcloud run deploy
$envYamlPath = Join-Path $PSScriptRoot "env.tmp.yaml"
try {
    $envYamlContent = @"
WAREHOUSE_ADDRESS: "$($env:WAREHOUSE_ADDRESS)"
WAREHOUSE_LAT: "$($env:WAREHOUSE_LAT)"
WAREHOUSE_LNG: "$($env:WAREHOUSE_LNG)"
"@
    if ($env:GEOAPIFY_API_KEY) {
        $envYamlContent += "`nGEOAPIFY_API_KEY: `"$($env:GEOAPIFY_API_KEY)`""
    }
    Set-Content -Path $envYamlPath -Value $envYamlContent -Encoding UTF8

    # 5. Deploy container to Cloud Run
    Write-Host "Deploying container image to Cloud Run service '$ServiceName'..." -ForegroundColor Cyan
    $ErrorActionPreference = 'Continue'
    gcloud run deploy $ServiceName `
        --image=$imageUri `
        --platform=managed `
        --region=$Region `
        --min-instances=0 `
        --port=8080 `
        --no-allow-unauthenticated `
        --env-vars-file="$envYamlPath" `
        --project=$ProjectId
    $deployExitCode = $LASTEXITCODE
    $ErrorActionPreference = $oldEap

    # 6. Post-Deploy Prune: Clean up superseded image digests in Artifact Registry
    if ($deployExitCode -eq 0) {
        Write-Host "`n[Prune] Verifying active Cloud Run revision and serving image SHA..." -ForegroundColor Cyan

        $ErrorActionPreference = 'Continue'

        $serviceCmd = "gcloud run services describe $ServiceName --region $Region --project $ProjectId --format=`"json(status.traffic, status.latestReadyRevisionName)`" 2>NUL"
        $serviceJsonRaw = (cmd.exe /c $serviceCmd) | Out-String

        $servingDigest = $null
        $activeRevisionName = $null

        if ($serviceJsonRaw) {
            try {
                $serviceData = $serviceJsonRaw | ConvertFrom-Json
                $trafficList = $serviceData.status.traffic
                $latestReady = $serviceData.status.latestReadyRevisionName

                $activeTraffic = $trafficList | Where-Object { $_.percent -gt 0 } | Select-Object -First 1
                if ($activeTraffic -and $activeTraffic.revisionName) {
                    $activeRevisionName = $activeTraffic.revisionName
                } elseif ($latestReady) {
                    $activeRevisionName = $latestReady
                }
            } catch {
                Write-Warning "[Prune] Could not parse Cloud Run service status JSON."
            }
        }

        if ($activeRevisionName) {
            $revCmd = "gcloud run revisions describe $activeRevisionName --region $Region --project $ProjectId --format=`"json(status.containerStatuses, spec.containers)`" 2>NUL"
            $revisionJsonRaw = (cmd.exe /c $revCmd) | Out-String

            if ($revisionJsonRaw) {
                try {
                    $revData = $revisionJsonRaw | ConvertFrom-Json
                    $rawImageRef = $null

                    if ($revData.status.containerStatuses -and $revData.status.containerStatuses[0].imageDigest) {
                        $rawImageRef = $revData.status.containerStatuses[0].imageDigest
                    } elseif ($revData.spec.containers -and $revData.spec.containers[0].image) {
                        $rawImageRef = $revData.spec.containers[0].image
                    }

                    if ($rawImageRef -match "(sha256:[a-f0-9]{64})") {
                        $servingDigest = $Matches[1]
                    }
                } catch {
                    Write-Warning "[Prune] Could not parse Cloud Run revision JSON."
                }
            }
        }

        if (-not $servingDigest -or $servingDigest -notmatch "^sha256:[a-f0-9]{64}$") {
            Write-Warning "[Prune] Could not verify active serving digest SHA. Skipping digest pruning to safeguard deployment."
        } else {
            Write-Host "[Prune] Active serving revision: $activeRevisionName" -ForegroundColor Green
            Write-Host "[Prune] Active serving digest SHA: $servingDigest" -ForegroundColor Green
            Write-Host "[Prune] Querying Artifact Registry for image digests..." -ForegroundColor Cyan

            $repoPath = "${Region}-docker.pkg.dev/${ProjectId}/${RepoName}/${ServiceName}"
            $listCmd = "gcloud artifacts docker images list $repoPath --format=`"value(DIGEST)`" 2>NUL"
            $allDigests = (cmd.exe /c $listCmd)

            $prunedCount = 0
            $failedCount = 0

            foreach ($dRaw in $allDigests) {
                $d = ([string]$dRaw).Trim()

                if ([string]::IsNullOrWhiteSpace($d) -or $d -eq $servingDigest) {
                    continue
                }

                Write-Host "  -> Pruning superseded digest: $d" -ForegroundColor Yellow
                & cmd.exe /c "gcloud artifacts docker images delete `"$repoPath@$d`" --quiet --delete-tags 2>NUL" | Out-Null
                if ($LASTEXITCODE -eq 0) {
                    $prunedCount++
                } else {
                    Write-Warning "  [!] Failed to delete digest $d"
                    $failedCount++
                }
            }

            Write-Host "`n[Prune Summary] Pruned: $prunedCount | Failures: $failedCount | Active Preserved: 1 ($servingDigest)" -ForegroundColor Green
        }
        $ErrorActionPreference = $oldEap
    }
}
finally {
    if (Test-Path $envYamlPath) {
        Remove-Item -LiteralPath $envYamlPath -Force -ErrorAction SilentlyContinue
    }
}

# 8. Grant roles/run.invoker to active authenticated gcloud user
$ErrorActionPreference = 'Continue'
$activeUserCmd = "gcloud config get-value account 2>NUL"
$activeUser = (cmd.exe /c $activeUserCmd)
if ($activeUser) {
    $activeUser = $activeUser.Trim()
    Write-Host "Granting 'roles/run.invoker' to local user ($activeUser)..." -ForegroundColor Cyan
    & cmd.exe /c "gcloud run services add-iam-policy-binding $ServiceName --region=$Region --member=`"user:$activeUser`" --role=`"roles/run.invoker`" --project=$ProjectId 2>NUL" | Out-Null
}

$urlCmd = "gcloud run services describe $ServiceName --platform=managed --region=$Region --project=$ProjectId --format=`"value(status.url)`" 2>NUL"
$serviceUrl = (cmd.exe /c $urlCmd)
if ($serviceUrl) { $serviceUrl = $serviceUrl.Trim() }
$ErrorActionPreference = $oldEap

Write-Host ""
Write-Host "=== Redeploy Complete ===" -ForegroundColor Green
Write-Host "Service URL: $serviceUrl" -ForegroundColor Yellow


