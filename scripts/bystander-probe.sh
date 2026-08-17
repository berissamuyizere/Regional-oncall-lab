#!/usr/bin/env bash
# Bystander probe: measure /api/patients/recent while OPS-2201 search load runs.
#
# Goal: prove blast radius — does the search storm take down unrelated routes?
# Run AFTER the search fix is deployed (lean SELECT + LIMIT 100 + index).
#
# Usage:
#   docker-compose up -d --build
#   docker-compose exec capacity-api bash /usr/local/bin/seed.sh
#   ./scripts/bystander-probe.sh
#
# Why this script exists:
#   A naive "curl during k6" can return 503 if MAX_INFLIGHT is too low — that's
#   load shedding, not blast radius. This script captures baseline first, waits
#   for steady-state search load, then probes /recent and reports pass/fail.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

BASE_URL="${BASE_URL:-http://localhost:3000}"
K6="${K6:-$HOME/.local/bin/k6}"
OUT="${OUT:-evidence/OPS-2201-bystander-recent.txt}"
SLO_MS="${SLO_MS:-300}"

probe() {
  local label="$1"
  local path="$2"
  curl -s -o /dev/null -w "${label}: HTTP %{http_code} time_total=%{time_total}s size=%{size_download}B\n" \
    "${BASE_URL}${path}"
}

ms_from_curl_line() {
  # input: "... time_total=0.012345s ..."
  echo "$1" | sed -n 's/.*time_total=\([0-9.]*\)s.*/\1/p' | awk '{printf "%.0f", $1 * 1000}'
}

if ! curl -sf "${BASE_URL}/health" >/dev/null; then
  echo "ERROR: API not healthy at ${BASE_URL}. Start the stack first." >&2
  exit 1
fi

if [[ ! -x "$K6" && ! command -v k6 >/dev/null ]]; then
  echo "ERROR: k6 not found. Set K6= or install k6." >&2
  exit 1
fi
K6="$(command -v k6 2>/dev/null || echo "$K6")"

TMP="$(mktemp)"
{
  echo "=== Bystander probe: /api/patients/recent during OPS-2201 search load ==="
  date
  echo
  echo "--- Step 1: baseline (no load) ---"
  for i in 1 2 3; do probe "baseline recent $i" "/api/patients/recent"; done
  echo
  echo "--- Step 2: start search storm (200 VUs, 30s) ---"
} >"$TMP"

echo "Starting OPS-2201 search load in background..."
"$K6" run --quiet load-tests/reproduce-OPS-2201.js >"${TMP}.k6" 2>&1 &
K6PID=$!
cleanup() { kill "$K6PID" 2>/dev/null || true; wait "$K6PID" 2>/dev/null || true; }
trap cleanup EXIT

# Wait for all 200 VUs to ramp and reach steady state
sleep 12

{
  echo "--- Step 3: bystander probes during search storm ---"
  echo "Note: probes must return HTTP 200. 503 here means MAX_INFLIGHT blocked"
  echo "      the request (load shedding), not search blast radius."
  echo
} >>"$TMP"

PASS=0
FAIL=0
SLOW=0
while IFS= read -r line; do
  echo "$line" >>"$TMP"
  code="$(echo "$line" | sed -n 's/.*HTTP \([0-9]*\).*/\1/p')"
  ms="$(ms_from_curl_line "$line")"
  if [[ "$code" == "200" && "$ms" -le "$SLO_MS" ]]; then
    PASS=$((PASS + 1))
  elif [[ "$code" == "200" ]]; then
    SLOW=$((SLOW + 1))
  else
    FAIL=$((FAIL + 1))
  fi
done < <(
  for i in 1 2 3 4 5 6 7 8 9 10; do
    probe "bystander recent $i" "/api/patients/recent"
    sleep 0.3
  done
  probe "control search (same storm)" "/api/patients/search?lastName=Smith"
)

wait "$K6PID" 2>/dev/null || true
trap - EXIT

{
  echo
  echo "--- Step 4: recovery (load stopped) ---"
  for i in 1 2 3; do probe "recovery recent $i" "/api/patients/recent"; done
  echo
  echo "--- Summary ---"
  echo "SLO: HTTP 200 and time_total <= ${SLO_MS}ms"
  echo "Bystander probes passing: ${PASS}/10"
  echo "Bystander probes slow (200 but > SLO): ${SLOW}/10"
  echo "Bystander probes failed (non-200): ${FAIL}/10"
  if [[ "$FAIL" -eq 0 && "$SLOW" -eq 0 ]]; then
    echo "RESULT: PASS — /recent stays healthy during search storm"
  elif [[ "$FAIL" -gt 0 ]]; then
    echo "RESULT: INCONCLUSIVE — non-200 responses likely from MAX_INFLIGHT load shedding."
    echo "        Rebuild API with MAX_INFLIGHT=500 (see docker-compose.yml) and re-run."
  else
    echo "RESULT: PARTIAL — /recent responds but exceeds ${SLO_MS}ms SLO"
  fi
  echo
  echo "--- k6 search run (tail) ---"
  tail -20 "${TMP}.k6" 2>/dev/null || true
} >>"$TMP"

rm -f "${TMP}.k6"
cp "$TMP" "$OUT"
cat "$OUT"

if [[ "$FAIL" -gt 0 ]]; then
  exit 2
fi
