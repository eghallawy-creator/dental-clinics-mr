#!/usr/bin/env bash
# The CI database and all fixtures are synthetic. Recreate it before each run.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p artifacts/api-smoke
api_pid=
stop_api() {
  if [ -n "$api_pid" ]; then
    kill "$api_pid" 2>/dev/null || true
    wait "$api_pid" 2>/dev/null || true
    api_pid=
  fi
}
trap stop_api EXIT INT TERM
for suite in smoke_api smoke_business; do
  # smoke_api includes RS256 token and device-HMAC PowerSync upload/replay tests.
  # The shared login limiter stays enabled. Independent suites get fresh processes.
  dotnet backend/Dental.Api/bin/Release/net10.0/Dental.Api.dll > "artifacts/api-smoke/$suite-api.log" 2>&1 &
  api_pid=$!
  ready=false
  for attempt in $(seq 1 35); do
    if curl -fsS "${DENTAL_TEST_BASE:-http://127.0.0.1:5000}/health" >/dev/null 2>&1; then
      ready=true
      break
    fi
    if ! kill -0 "$api_pid" 2>/dev/null; then break; fi
    sleep 2
  done
  if [ "$ready" != true ]; then
    cat "artifacts/api-smoke/$suite-api.log"
    exit 1
  fi
  python3 "scripts/$suite.py" | tee "artifacts/api-smoke/$suite.txt"
  stop_api
done
