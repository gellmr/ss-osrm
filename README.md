# OSRM Microservice (`ss-osrm`)

Python / FastAPI microservice providing OSRM backed routing / multi-stop dispatch calculations within Western Australia. \
This service is consumed by the [`rwasp-gcp`](https://github.com/gellmr/RwASP) **Sports Store** application mapping features.

<img width="933" height="871" alt="image" src="https://github.com/user-attachments/assets/2aa8b12d-e70f-480a-beb9-4d8a3ec9b696" />

## Endpoints
- `GET /health`: Health and engine status check
- `POST /single-order`: Routing from warehouse (or custom origin) to delivery destination
- `POST /multi-stop`: Multi-stop dispatch route starting and ending at warehouse
- `POST /all-inside`: Validates array of coordinates are within routable map coverage

## GCP Deployment
- `./gcp/provision.ps1 -Up`: Idempotently creates GCP Artifact Registry and enables APIs
- `./gcp/provision.ps1 -Down`: Complete teardown of GCP resources
- `./gcp/redeploy.ps1`: Processes OSRM graph, builds container image, pushes to Artifact Registry, deploys to Cloud Run with scale-to-zero

## Testing
- `./test/health.ps1`
- `./test/single-order.ps1`
- `./test/multi-stop.ps1`
- `./test/all-inside.ps1`
