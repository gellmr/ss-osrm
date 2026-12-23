[CmdletBinding()]
param(
    [switch]$Up,
    [switch]$Down
)

$ErrorActionPreference = 'Stop'

function Show-Usage {
    Write-Host "Usage:" -ForegroundColor Yellow
    Write-Host "  ./gcp/provision.ps1 -Up     Provision ss-osrm GCP infrastructure idempotently"
    Write-Host "  ./gcp/provision.ps1 -Down   Tear down all ss-osrm GCP infrastructure"
    Write-Host ""
}

if (-not $Up -and -not $Down) {
    Show-Usage
    exit 0
}

$ProjectId = "ss-osrm"
$Region    = if ($env:GCP_REGION) { $env:GCP_REGION } else { "australia-southeast1" }
$RepoName  = "ss-osrm-repo"

Write-Host "Checking gcloud authentication and selected project..." -ForegroundColor Cyan

# Prevent gcloud stderr diagnostic messages from triggering NativeCommandError in PowerShell
$oldEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'

# Ensure gcloud is pointing to the right project
Write-Host "`nSetting active GCP project to $ProjectId..."
gcloud config set project $ProjectId --quiet 2>$null | Out-Null

$currentProject = (gcloud config get-value project 2>$null).Trim()
$ErrorActionPreference = $oldEap

if ($currentProject -ne $ProjectId) {
    Write-Error "Current GCP project is '$currentProject'. Please run 'gcloud config set project $ProjectId' first."
    exit 1
}

if ($Up) {
    Write-Host "=== Provisioning GCP Resources for $ProjectId ===" -ForegroundColor Green

    Write-Host "Enabling required APIs..." -ForegroundColor Cyan
    $ErrorActionPreference = 'Continue'
    gcloud services enable `
        run.googleapis.com `
        artifactregistry.googleapis.com `
        cloudbuild.googleapis.com `
        iam.googleapis.com --project $ProjectId 2>$null
    $ErrorActionPreference = $oldEap

    Write-Host "Checking Artifact Registry repository '$RepoName'..." -ForegroundColor Cyan
    $ErrorActionPreference = 'Continue'
    $existingRepo = (gcloud artifacts repositories list --project $ProjectId --location $Region --filter="name:$RepoName" --format="value(name)" 2>$null)
    $ErrorActionPreference = $oldEap

    if (-not $existingRepo) {
        Write-Host "Creating Artifact Registry repository '$RepoName' in $Region..." -ForegroundColor Yellow
        $ErrorActionPreference = 'Continue'
        gcloud artifacts repositories create $RepoName `
            --repository-format=docker `
            --location=$Region `
            --description="Docker repository for OSRM Perth Microservice" `
            --project $ProjectId 2>$null
        $ErrorActionPreference = $oldEap
    } else {
        Write-Host "Artifact Registry repository '$RepoName' already exists." -ForegroundColor Green
    }

    # Configure Artifact Registry cleanup policy as automated safety net (purges untagged images older than 1 day)
    Write-Host "Setting Artifact Registry cleanup policy for '$RepoName'..." -ForegroundColor Cyan
    $policyJsonPath = Join-Path $env:TEMP "ar-cleanup-policy.json"
    $policyJsonContent = @"
[
  {
    "name": "delete-untagged-images",
    "action": "DELETE",
    "condition": {
      "tagState": "UNTAGGED",
      "olderThan": "1d"
    }
  },
  {
    "name": "keep-latest-version",
    "action": "KEEP",
    "mostRecentVersions": {
      "keepCount": 1
    }
  }
]
"@
    try {
        Set-Content -Path $policyJsonPath -Value $policyJsonContent -Encoding UTF8
        $ErrorActionPreference = 'Continue'
        gcloud artifacts repositories set-cleanup-policies $RepoName `
            --location=$Region `
            --policy="$policyJsonPath" `
            --project=$ProjectId --quiet 2>$null
        $ErrorActionPreference = $oldEap
    }
    finally {
        if (Test-Path $policyJsonPath) {
            Remove-Item -LiteralPath $policyJsonPath -Force -ErrorAction SilentlyContinue
        }
    }

    Write-Host "=== Provisioning Complete ===" -ForegroundColor Green
}

if ($Down) {
    Write-Host "=== Teardown GCP Resources for $ProjectId ===" -ForegroundColor Yellow

    Write-Host "Checking Cloud Run service 'ss-osrm'..." -ForegroundColor Cyan
    $ErrorActionPreference = 'Continue'
    $serviceExists = (gcloud run services list --project $ProjectId --region $Region --filter="SERVICE:ss-osrm" --format="value(SERVICE)" 2>$null)
    $ErrorActionPreference = $oldEap

    if ($serviceExists) {
        Write-Host "Deleting Cloud Run service 'ss-osrm'..." -ForegroundColor Yellow
        $ErrorActionPreference = 'Continue'
        gcloud run services delete ss-osrm --region $Region --quiet --project $ProjectId 2>$null
        $ErrorActionPreference = $oldEap
    } else {
        Write-Host "Cloud Run service 'ss-osrm' does not exist." -ForegroundColor DarkGray
    }

    $ErrorActionPreference = 'Continue'
    $existingRepo = (gcloud artifacts repositories list --project $ProjectId --location $Region --filter="name:$RepoName" --format="value(name)" 2>$null)
    $ErrorActionPreference = $oldEap

    if ($existingRepo) {
        Write-Host "Deleting Artifact Registry repository '$RepoName'..." -ForegroundColor Yellow
        $ErrorActionPreference = 'Continue'
        gcloud artifacts repositories delete $RepoName --location $Region --quiet --project $ProjectId 2>$null
        $ErrorActionPreference = $oldEap
    } else {
        Write-Host "Artifact Registry repository '$RepoName' does not exist." -ForegroundColor DarkGray
    }

    Write-Host "=== Teardown Complete ===" -ForegroundColor Green
}

