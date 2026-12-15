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
$currentProject = (gcloud config get-value project 2>$null).Trim()
if ($currentProject -ne $ProjectId) {
    Write-Error "Current GCP project is '$currentProject'. Please run 'gcloud config set project $ProjectId' first."
    exit 1
}

if ($Up) {
    Write-Host "=== Provisioning GCP Resources for $ProjectId ===" -ForegroundColor Green

    Write-Host "Enabling required APIs..." -ForegroundColor Cyan
    gcloud services enable `
        run.googleapis.com `
        artifactregistry.googleapis.com `
        cloudbuild.googleapis.com `
        iam.googleapis.com --project $ProjectId

    Write-Host "Checking Artifact Registry repository '$RepoName'..." -ForegroundColor Cyan
    $existingRepo = gcloud artifacts repositories list --project $ProjectId --location $Region --filter="name:$RepoName" --format="value(name)" 2>$null
    if (-not $existingRepo) {
        Write-Host "Creating Artifact Registry repository '$RepoName' in $Region..." -ForegroundColor Yellow
        gcloud artifacts repositories create $RepoName `
            --repository-format=docker `
            --location=$Region `
            --description="Docker repository for OSRM Perth Microservice" `
            --project $ProjectId
    } else {
        Write-Host "Artifact Registry repository '$RepoName' already exists." -ForegroundColor Green
    }

    Write-Host "=== Provisioning Complete ===" -ForegroundColor Green
}

if ($Down) {
    Write-Host "=== Teardown GCP Resources for $ProjectId ===" -ForegroundColor Yellow

    Write-Host "Checking Cloud Run service 'ss-osrm'..." -ForegroundColor Cyan
    $serviceExists = gcloud run services list --project $ProjectId --region $Region --filter="SERVICE:ss-osrm" --format="value(SERVICE)" 2>$null
    if ($serviceExists) {
        Write-Host "Deleting Cloud Run service 'ss-osrm'..." -ForegroundColor Yellow
        gcloud run services delete ss-osrm --region $Region --quiet --project $ProjectId
    } else {
        Write-Host "Cloud Run service 'ss-osrm' does not exist." -ForegroundColor DarkGray
    }

    $existingRepo = gcloud artifacts repositories list --project $ProjectId --location $Region --filter="name:$RepoName" --format="value(name)" 2>$null
    if ($existingRepo) {
        Write-Host "Deleting Artifact Registry repository '$RepoName'..." -ForegroundColor Yellow
        gcloud artifacts repositories delete $RepoName --location $Region --quiet --project $ProjectId
    } else {
        Write-Host "Artifact Registry repository '$RepoName' does not exist." -ForegroundColor DarkGray
    }

    Write-Host "=== Teardown Complete ===" -ForegroundColor Green
}
