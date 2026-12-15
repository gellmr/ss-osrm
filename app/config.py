import os
from pydantic import BaseModel

def _env_float(name: str) -> float:
    val = os.getenv(name)
    if not val:
        raise ValueError(f"Missing required environment variable: {name}")
    try:
        return float(val)
    except ValueError as exc:
        raise ValueError(f"Invalid float for {name}: {val!r}") from exc

class WarehouseConfig(BaseModel):
    address: str = os.getenv("WAREHOUSE_ADDRESS", "")
    latitude: float = _env_float("WAREHOUSE_LAT")
    longitude: float = _env_float("WAREHOUSE_LNG")

    def __init__(self, **data):
        super().__init__(**data)
        if not self.address:
            raise ValueError(
                "Warehouse enviro vars are missing! Please ensure WAREHOUSE_ADDRESS / WAREHOUSE_LAT / WAREHOUSE_LNG are set."
            )

class Settings(BaseModel):
    app_name: str = "Perth OSRM Routing & Dispatch Service"
    osrm_backend_url: str = os.getenv("OSRM_BACKEND_URL", "http://127.0.0.1:5000")
    warehouse: WarehouseConfig = WarehouseConfig()
    max_road_snap_distance_meters: float = float(os.getenv("MAX_ROAD_SNAP_DISTANCE_METERS", "2000.0"))

settings = Settings()

