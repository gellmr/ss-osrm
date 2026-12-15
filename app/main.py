from fastapi import FastAPI, HTTPException, status
from fastapi.middleware.cors import CORSMiddleware
from app.config import settings
from app.osrm_client import osrm_client
from app.services import route_service
from app.schemas import (
    SingleOrderRouteRequest, SingleOrderRouteResponse,
    MultiStopRouteRequest, MultiStopRouteResponse,
    AllInsideRequest, AllInsideResponse,
    HealthResponse, Location
)

app = FastAPI(
    title="Perth OSRM Microservice",
    description="Dedicated OSRM routing and dispatch service for Perth Western Australia",
    version="1.0.0"
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

@app.get("/health", response_model=HealthResponse, tags=["Health"])
@app.get("/api/health", response_model=HealthResponse, include_in_schema=False)
async def get_health():
    is_osrm_ok = await osrm_client.check_health()
    return HealthResponse(
        status="ok" if is_osrm_ok else "degraded",
        osrm_connected=is_osrm_ok,
        osrm_backend_url=settings.osrm_backend_url,
        warehouse=Location(
            lat=settings.warehouse.latitude,
            lng=settings.warehouse.longitude
        ),
        warehouse_address=settings.warehouse.address
    )

@app.post("/single-order", response_model=SingleOrderRouteResponse, tags=["Routing"])
@app.post("/route/single-order", response_model=SingleOrderRouteResponse, include_in_schema=False)
@app.post("/api/route/single-order", response_model=SingleOrderRouteResponse, include_in_schema=False)
async def single_order_route(req: SingleOrderRouteRequest):
    try:
        return await route_service.calculate_single_order_route(req)
    except Exception as ex:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to calculate single order route: {str(ex)}"
        )

@app.post("/multi-stop", response_model=MultiStopRouteResponse, tags=["Dispatch"])
@app.post("/route/multi-stop", response_model=MultiStopRouteResponse, include_in_schema=False)
@app.post("/api/route/multi-stop", response_model=MultiStopRouteResponse, include_in_schema=False)
async def multi_stop_route(req: MultiStopRouteRequest):
    try:
        return await route_service.calculate_multi_stop_route(req)
    except Exception as ex:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to calculate multi-stop route: {str(ex)}"
        )

@app.post("/all-inside", response_model=AllInsideResponse, tags=["Validation"])
@app.post("/route/all-inside", response_model=AllInsideResponse, include_in_schema=False)
@app.post("/api/route/all-inside", response_model=AllInsideResponse, include_in_schema=False)
async def check_all_inside(req: AllInsideRequest):
    try:
        return await route_service.check_all_inside(req)
    except Exception as ex:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to validate coordinates against map area: {str(ex)}"
        )
