import httpx
import logging
from typing import List, Dict, Any, Tuple, Optional
from app.config import settings

logger = logging.getLogger("osrm_client")

class OSRMClient:
    def __init__(self, base_url: str = settings.osrm_backend_url):
        self.base_url = base_url.rstrip('/')

    async def check_health(self) -> bool:
        """Check if osrm-routed service is responsive."""
        try:
            lat = settings.warehouse.latitude
            lng = settings.warehouse.longitude
            url = f"{self.base_url}/nearest/v1/driving/{lng},{lat}"
            async with httpx.AsyncClient(timeout=3.0) as client:
                res = await client.get(url)
                return res.status_code == 200
        except Exception as ex:
            logger.warning(f"OSRM health check failed: {ex}")
            return False

    async def get_route(self, origin: Tuple[float, float], destination: Tuple[float, float]) -> Dict[str, Any]:
        """
        Get single route between origin and destination.
        Coordinates passed as (lat, lng).
        OSRM HTTP API expects {lng},{lat};{lng},{lat}
        """
        orig_lat, orig_lng = origin
        dest_lat, dest_lng = destination

        coords_str = f"{orig_lng},{orig_lat};{dest_lng},{dest_lat}"
        url = f"{self.base_url}/route/v1/driving/{coords_str}?overview=full&geometries=geojson&steps=true"

        async with httpx.AsyncClient(timeout=10.0) as client:
            res = await client.get(url)
            if res.status_code != 200:
                raise RuntimeError(f"OSRM route query failed with HTTP {res.status_code}: {res.text}")
            return res.json()

    async def get_trip(self, coordinates: List[Tuple[float, float]]) -> Dict[str, Any]:
        """
        Get TSP multi-stop trip starting and ending at coordinates[0] (Warehouse).
        Coordinates passed as list of (lat, lng).
        """
        formatted_coords = [f"{lng},{lat}" for lat, lng in coordinates]
        coords_str = ";".join(formatted_coords)
        url = f"{self.base_url}/trip/v1/driving/{coords_str}?source=first&destination=first&roundtrip=true&overview=full&geometries=geojson&steps=true"

        async with httpx.AsyncClient(timeout=15.0) as client:
            res = await client.get(url)
            if res.status_code != 200:
                raise RuntimeError(f"OSRM trip query failed with HTTP {res.status_code}: {res.text}")
            return res.json()

    async def check_nearest(self, lat: float, lng: float) -> Tuple[bool, Optional[float]]:
        """
        Query OSRM /nearest to find distance in meters from given point to nearest routable road segment.
        Returns (True, distance_meters) if a road node was snapped, or (False, None) on error/failure.
        """
        url = f"{self.base_url}/nearest/v1/driving/{lng},{lat}?number=1"
        try:
            async with httpx.AsyncClient(timeout=5.0) as client:
                res = await client.get(url)
                if res.status_code != 200:
                    return False, None
                data = res.json()
                if data.get("code") == "Ok" and data.get("waypoints"):
                    distance = data["waypoints"][0].get("distance")
                    if distance is not None:
                        return True, float(distance)
                return False, None
        except Exception as ex:
            logger.warning(f"OSRM nearest check failed for ({lat}, {lng}): {ex}")
            return False, None

osrm_client = OSRMClient()
