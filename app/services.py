from typing import List, Optional
from app.config import settings
from app.osrm_client import osrm_client
from app.schemas import (
    SingleOrderRouteRequest, SingleOrderRouteResponse, Location, RouteStep,
    MultiStopRouteRequest, MultiStopRouteResponse, StopWaypoint,
    AllInsideRequest, AllInsideResponse, LocationInsideResult
)

def _encode_polyline(coordinates: List[List[float]]) -> str:
    """Encode list of [lat, lng] into Google Polyline format."""
    def encode_number(num):
        num = num << 1
        if num < 0:
            num = ~num
        res = []
        while num >= 0x20:
            res.append(chr((0x20 | (num & 0x1f)) + 63))
            num >>= 5
        res.append(chr(num + 63))
        return "".join(res)

    result = []
    prev_lat = 0
    prev_lng = 0
    for lat, lng in coordinates:
        late5 = int(round(lat * 1e5))
        lnge5 = int(round(lng * 1e5))
        dlat = late5 - prev_lat
        dlng = lnge5 - prev_lng
        prev_lat = late5
        prev_lng = lnge5
        result.append(encode_number(dlat))
        result.append(encode_number(dlng))
    return "".join(result)

class RouteService:
    async def calculate_single_order_route(self, req: SingleOrderRouteRequest) -> SingleOrderRouteResponse:
        origin_loc = req.origin or Location(lat=settings.warehouse.latitude, lng=settings.warehouse.longitude)
        dest_loc = req.destination

        osrm_data = await osrm_client.get_route(
            (origin_loc.lat, origin_loc.lng),
            (dest_loc.lat, dest_loc.lng)
        )

        routes = osrm_data.get("routes", [])
        if not routes:
            raise RuntimeError("No route found between origin and destination.")

        primary_route = routes[0]
        distance_meters = float(primary_route.get("distance", 0.0))
        duration_seconds = float(primary_route.get("duration", 0.0))

        geojson_coords = primary_route.get("geometry", {}).get("coordinates", [])
        lat_lng_coords = [[c[1], c[0]] for c in geojson_coords]
        polyline_str = _encode_polyline(lat_lng_coords)

        steps = []
        for leg in primary_route.get("legs", []):
            for step in leg.get("steps", []):
                instruction = step.get("maneuver", {}).get("type", "continue")
                name = step.get("name", "")
                dist = float(step.get("distance", 0.0))
                dur = float(step.get("duration", 0.0))
                steps.append(RouteStep(
                    instruction=instruction,
                    distance_meters=dist,
                    duration_seconds=dur,
                    name=name
                ))

        return SingleOrderRouteResponse(
            order_id=req.order_id,
            origin=origin_loc,
            destination=dest_loc,
            distance_meters=round(distance_meters, 2),
            distance_km=round(distance_meters / 1000.0, 2),
            duration_seconds=round(duration_seconds, 2),
            duration_minutes=round(duration_seconds / 60.0, 2),
            polyline=polyline_str,
            coordinates=lat_lng_coords,
            steps=steps
        )

    async def calculate_multi_stop_route(self, req: MultiStopRouteRequest) -> MultiStopRouteResponse:
        wh_loc = req.warehouse or Location(lat=settings.warehouse.latitude, lng=settings.warehouse.longitude)
        
        coords_list = [(wh_loc.lat, wh_loc.lng)]
        for stop in req.stops:
            coords_list.append((stop.location.lat, stop.location.lng))

        osrm_data = await osrm_client.get_trip(coords_list)
        trips = osrm_data.get("trips", [])
        waypoints = osrm_data.get("waypoints", [])

        if not trips:
            raise RuntimeError("Could not calculate optimal multi-stop route.")

        primary_trip = trips[0]
        total_distance = float(primary_trip.get("distance", 0.0))
        total_duration = float(primary_trip.get("duration", 0.0))

        geojson_coords = primary_trip.get("geometry", {}).get("coordinates", [])
        lat_lng_coords = [[c[1], c[0]] for c in geojson_coords]
        polyline_str = _encode_polyline(lat_lng_coords)

        # Build ordered_stops with K+1 entries:
        # Index 0: Warehouse Start (leg_dist = 0, leg_dur = 0)
        # Index 1..N: Drop 1..N (leg_dist = legs[i-1].distance)
        # Index N+1: Warehouse Return (leg_dist = legs[N].distance)
        trip_sequence = [None] * len(waypoints)
        for input_idx, wp in enumerate(waypoints):
            visit_order = wp.get("waypoint_index", 0)
            
            stop_id = None
            if input_idx > 0 and (input_idx - 1) < len(req.stops):
                stop_id = req.stops[input_idx - 1].id
                
            if 0 <= visit_order < len(trip_sequence):
                trip_sequence[visit_order] = {
                    "stop_id": stop_id,
                    "location": Location(lat=wp["location"][1], lng=wp["location"][0])
                }

        ordered_stops: List[StopWaypoint] = []
        legs = primary_trip.get("legs", [])

        # 1. Stop 0: Warehouse Start
        wh_item = trip_sequence[0] if len(trip_sequence) > 0 and trip_sequence[0] else None
        ordered_stops.append(StopWaypoint(
            stop_id=None,
            waypoint_order=0,
            location=wh_item["location"] if wh_item else wh_loc,
            distance_from_previous_meters=0.0,
            duration_from_previous_seconds=0.0
        ))

        # 2. Stop 1..N: Delivery Drops
        for seq_idx in range(1, len(trip_sequence)):
            item = trip_sequence[seq_idx]
            if item is None:
                continue
            leg_idx = seq_idx - 1
            leg_dist = float(legs[leg_idx].get("distance", 0.0)) if leg_idx < len(legs) else 0.0
            leg_dur = float(legs[leg_idx].get("duration", 0.0)) if leg_idx < len(legs) else 0.0

            ordered_stops.append(StopWaypoint(
                stop_id=item["stop_id"],
                waypoint_order=seq_idx,
                location=item["location"],
                distance_from_previous_meters=round(leg_dist, 2),
                duration_from_previous_seconds=round(leg_dur, 2)
            ))

        # 3. Final Stop N+1: Warehouse Return
        final_leg_idx = len(trip_sequence) - 1
        final_dist = float(legs[final_leg_idx].get("distance", 0.0)) if final_leg_idx < len(legs) else 0.0
        final_dur = float(legs[final_leg_idx].get("duration", 0.0)) if final_leg_idx < len(legs) else 0.0

        ordered_stops.append(StopWaypoint(
            stop_id=None,
            waypoint_order=len(trip_sequence),
            location=wh_item["location"] if wh_item else wh_loc,
            distance_from_previous_meters=round(final_dist, 2),
            duration_from_previous_seconds=round(final_dur, 2)
        ))

        return MultiStopRouteResponse(
            warehouse=wh_loc,
            total_distance_meters=round(total_distance, 2),
            total_distance_km=round(total_distance / 1000.0, 2),
            total_duration_seconds=round(total_duration, 2),
            total_duration_minutes=round(total_duration / 60.0, 2),
            ordered_stops=ordered_stops,
            polyline=polyline_str,
            coordinates=lat_lng_coords
        )

    async def check_all_inside(self, req: AllInsideRequest) -> AllInsideResponse:
        max_dist = req.max_distance_meters or settings.max_road_snap_distance_meters
        results: List[LocationInsideResult] = []
        all_inside = True

        for loc in req.locations:
            ok, dist = await osrm_client.check_nearest(loc.lat, loc.lng)
            is_inside = ok and (dist is not None) and (dist <= max_dist)
            if not is_inside:
                all_inside = False
            results.append(LocationInsideResult(
                location=loc,
                inside=is_inside,
                distance_to_road_meters=round(dist, 2) if dist is not None else None
            ))

        return AllInsideResponse(
            all_inside=all_inside,
            results=results
        )

route_service = RouteService()
