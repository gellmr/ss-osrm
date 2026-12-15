#!/bin/bash
set -e

echo "[ENTRYPOINT] Listing contents of /data:"
ls -la /data || true

# Search for the base OSRM file in /data
MAP_FILE=$(find /data -maxdepth 1 -type f -name "*.osrm" 2>/dev/null | head -n 1)

if [ -z "$MAP_FILE" ]; then
  MAP_FILE=$(find /data -maxdepth 1 -type f -name "*osrm*" ! -name "*.hsgr" ! -name "*.ebg" ! -name "*.names" ! -name "*.edges" ! -name "*.properties" ! -name "*.icd" ! -name "*.restrictions" ! -name "*.timestamp" ! -name "*.tls" ! -name "*.tld" 2>/dev/null | head -n 1)
fi

if [ -z "$MAP_FILE" ]; then
  echo "[ENTRYPOINT ERROR] No .osrm map artifact found in /data directory!"
  exit 1
fi

echo "[ENTRYPOINT] Found OSRM map data at: $MAP_FILE"
echo "[ENTRYPOINT] Starting osrm-routed --algorithm ch on 127.0.0.1:5000..."

osrm-routed --algorithm ch "$MAP_FILE" --ip 127.0.0.1 --port 5000 &
OSRM_PID=$!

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

