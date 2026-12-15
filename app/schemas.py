from typing import List, Optional
from pydantic import BaseModel, Field

class Location(BaseModel):
    lat: float = Field(..., description="Latitude in decimal degrees")
    lng: float = Field(..., description="Longitude in decimal degrees")

class NamedLocation(BaseModel):
    id: Optional[str] = Field(None, description="Identifier for stop/order", example="ORD-1001")
    location: Location

class SingleOrderRouteRequest(BaseModel):
    origin: Optional[Location] = Field(None, description="Starting location (Warehouse)")
    destination: Location = Field(..., description="Delivery destination location")
    order_id: Optional[str] = Field(None, description="Optional order reference ID", example="ORD-1001")

class RouteStep(BaseModel):
    instruction: str
    distance_meters: float
    duration_seconds: float
    name: Optional[str] = ""

class SingleOrderRouteResponse(BaseModel):
    order_id: Optional[str] = None
    origin: Location
    destination: Location
    distance_meters: float
    distance_km: float
    duration_seconds: float
    duration_minutes: float
    polyline: str
    coordinates: List[List[float]]
    steps: List[RouteStep]

class MultiStopRouteRequest(BaseModel):
    warehouse: Optional[Location] = Field(None, description="Warehouse start/end point")
    stops: List[NamedLocation] = Field(..., description="List of delivery destinations to visit")

class StopWaypoint(BaseModel):
    stop_id: Optional[str] = None
    waypoint_order: int
    location: Location
    distance_from_previous_meters: float
    duration_from_previous_seconds: float

class MultiStopRouteResponse(BaseModel):
    warehouse: Location
    total_distance_meters: float
    total_distance_km: float
    total_duration_seconds: float
    total_duration_minutes: float
    ordered_stops: List[StopWaypoint]
    polyline: str
    coordinates: List[List[float]]

class AllInsideRequest(BaseModel):
    locations: List[Location] = Field(..., description="List of coordinates to check against Perth map coverage")
    max_distance_meters: Optional[float] = Field(2000.0, description="Max acceptable distance in meters to a mapped road")

class LocationInsideResult(BaseModel):
    location: Location
    inside: bool
    distance_to_road_meters: Optional[float] = Field(
        None,
        description="Distance in meters to nearest road node, or None if no road segment was found"
    )

class AllInsideResponse(BaseModel):
    all_inside: bool
    results: List[LocationInsideResult]

class HealthResponse(BaseModel):
    status: str
    osrm_connected: bool
    osrm_backend_url: str
    warehouse: Location
    warehouse_address: str
