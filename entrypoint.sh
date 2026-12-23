#!/bin/bash
set -e

echo "[ENTRYPOINT] Listing contents of /data:"
ls -la /data || true

# Find any OSRM artifact file in /data and extract the base path ending in .osrm
ANY_OSRM_FILE=$(find /data -maxdepth 1 -type f -name "*osrm*" | head -n 1)

if [ -z "$ANY_OSRM_FILE" ]; then
  echo "[ENTRYPOINT ERROR] No .osrm map artifacts found in /data directory!"
  exit 1
fi

# Strip any trailing extension after .osrm to get the exact base path for osrm-routed
MAP_FILE=$(echo "$ANY_OSRM_FILE" | sed -E 's/(.*\.osrm).*/\1/')

echo "[ENTRYPOINT] Target OSRM base path: $MAP_FILE"
echo "[ENTRYPOINT] Starting osrm-routed --algorithm ch on 127.0.0.1:5000..."

osrm-routed --algorithm ch "$MAP_FILE" --ip 127.0.0.1 --port 5000 &
OSRM_PID=$!

# Read warehouse coordinates from environment variables
WH_LAT="${WAREHOUSE_LAT}"
WH_LNG="${WAREHOUSE_LNG}"

echo "[ENTRYPOINT] Waiting for osrm-routed to load map graph on port 5000..."
until curl -s "http://127.0.0.1:5000/nearest/v1/driving/${WH_LNG},${WH_LAT}" > /dev/null 2>&1; do
  sleep 0.2
done
echo "[ENTRYPOINT] osrm-routed is ready on port 5000."

echo "[ENTRYPOINT] Starting FastAPI / Uvicorn server on port ${PORT:-8080}..."
uvicorn app.main:app --host 0.0.0.0 --port "${PORT:-8080}" &
UVICORN_PID=$!

# Function to handle shutdown signals
shutdown_handler() {
  echo "[ENTRYPOINT] Received termination signal. Stopping processes..."
  kill -TERM "$OSRM_PID" 2>/dev/null || true
  kill -TERM "$UVICORN_PID" 2>/dev/null || true
  exit 0
}

trap shutdown_handler SIGINT SIGTERM

# Process monitor loop
while true; do
  if ! kill -0 "$OSRM_PID" 2>/dev/null; then
    echo "[ENTRYPOINT CRITICAL] osrm-routed process ($OSRM_PID) terminated unexpectedly!"
    kill -TERM "$UVICORN_PID" 2>/dev/null || true
    exit 1
  fi

  if ! kill -0 "$UVICORN_PID" 2>/dev/null; then
    echo "[ENTRYPOINT CRITICAL] Uvicorn process ($UVICORN_PID) terminated unexpectedly!"
    kill -TERM "$OSRM_PID" 2>/dev/null || true
    exit 1
  fi

  sleep 2
done



