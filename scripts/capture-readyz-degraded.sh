#!/usr/bin/env bash
# Capture C4 evidence: break secret → /readyz 503 → fix → recovery.
# Run after make up with APP_URL set to a reachable endpoint.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TF_DIR="${TF_DIR:-${ROOT}/terraform/envs/berissa}"
OUT="${ROOT}/evidence/04-health/readyz-degraded.txt"
APP_URL="${APP_URL:-$(cd "${TF_DIR}" && terraform output -raw app_url 2>/dev/null || echo http://127.0.0.1:3000)}"

mkdir -p "$(dirname "${OUT}")"
exec > >(tee "${OUT}") 2>&1

echo "=== C4 readyz degraded / recovery capture ==="
date -u
echo "APP_URL=${APP_URL}"
echo

probe() {
  local label="$1"
  curl -s -w "${label}: HTTP %{http_code} time=%{time_total}s\n" -o /tmp/readyz.body "${APP_URL}/readyz"
  cat /tmp/readyz.body
  echo
}

echo "--- baseline ---"
probe "readyz-before"

echo "--- MANUAL STEP: break the Secrets Manager secret (wrong password in LocalStack), then press Enter ---"
read -r _

echo "--- degraded (expect 503) ---"
probe "readyz-broken"

echo "--- MANUAL STEP: restore correct secret password, restart app if needed, press Enter ---"
read -r _

echo "--- recovered (expect 200) ---"
probe "readyz-after"

echo "Done. Review ${OUT}"
