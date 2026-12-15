# Perth OSRM Microservice (`ss-osrm`)

FastAPI microservice providing OSRM-backed Perth Western Australia routing and multi-stop dispatch calculations for Sports Store (`awasp-gcp` and `rwasp-gcp`).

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
