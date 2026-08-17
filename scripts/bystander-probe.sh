#!/usr/bin/env bash
# Bystander probe: hit /api/patients/recent while OPS-2201 search load runs.
# Usage: ./scripts/bystander-probe.sh
set -euo pipefail
BASE_URL="${BASE_URL:-http://localhost:3000}"
K6="${K6:-$HOME/.local/bin/k6}"

echo "Starting OPS-2201 search load in background..."
"$K6" run load-tests/reproduce-OPS-2201.js &
K6PID=$!
trap 'kill "$K6PID" 2>/dev/null || true' EXIT

sleep 10
OUT="evidence/OPS-2201-bystander-recent.txt"
{
  echo "=== Bystander probe: /api/patients/recent during OPS-2201 search load ==="
  date
  for i in 1 2 3 4 5; do
    curl -s -o /dev/null -w "recent probe $i: HTTP %{http_code} time_total=%{time_total}s size=%{size_download}B\n" \
      "$BASE_URL/api/patients/recent"
    sleep 0.5
  done
  curl -s -o /dev/null -w "search probe: HTTP %{http_code} time_total=%{time_total}s size=%{size_download}B\n" \
    "$BASE_URL/api/patients/search?lastName=Smith"
} | tee "$OUT"

wait "$K6PID"
trap - EXIT
echo "Done. Results in $OUT"
