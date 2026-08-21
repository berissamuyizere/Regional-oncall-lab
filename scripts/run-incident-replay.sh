#!/usr/bin/env bash
# Run all four k6 incident scripts and save output under evidence/07-incidents/.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
K6="${K6:-$HOME/.local/bin/k6}"
BASE_URL="${BASE_URL:-http://127.0.0.1:3000}"

for id in 2201 2202 2203 2204; do
  out="${ROOT}/evidence/07-incidents/${id}/k6-replay.txt"
  mkdir -p "$(dirname "${out}")"
  echo ">> reproduce-OPS-${id} → ${out}"
  "${K6}" run "${ROOT}/load-tests/reproduce-OPS-${id}.js" \
    -e BASE_URL="${BASE_URL}" 2>&1 | tee "${out}"
done

echo "Done. Add alert firing screenshots to each evidence/07-incidents/<id>/ folder."
