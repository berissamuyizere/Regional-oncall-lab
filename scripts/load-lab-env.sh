#!/usr/bin/env bash
# Load Aiven + LocalStack env for make up.
# Usage: source scripts/load-lab-env.sh
set -a
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${ENV_FILE:-${ROOT}/.env.local}"

if [[ -f "${ENV_FILE}" ]]; then
  # shellcheck source=/dev/null
  source "${ENV_FILE}"
fi

: "${LOCALSTACK_AUTH_TOKEN:?Set LOCALSTACK_AUTH_TOKEN in .env.local or export it}"
: "${AIVEN_HOST:?Set AIVEN_HOST}"
: "${AIVEN_PORT:?Set AIVEN_PORT}"
: "${AIVEN_PASSWORD:?Set AIVEN_PASSWORD}"

export TF_WHO="${TF_WHO:-berissa}"
export TF_DIR="${TF_DIR:-${ROOT}/terraform/envs/${TF_WHO}}"
export AIVEN_USER="${AIVEN_USER:-avnadmin}"
export AIVEN_DB="${AIVEN_DB:-capacity_lab}"
export AIVEN_CA_PATH="${AIVEN_CA_PATH:-${ROOT}/secrets/aiven-ca.pem}"
export AWS_ACCESS_KEY_ID="${AWS_ACCESS_KEY_ID:-test}"
export AWS_SECRET_ACCESS_KEY="${AWS_SECRET_ACCESS_KEY:-test}"
export AWS_DEFAULT_REGION="${AWS_DEFAULT_REGION:-us-east-1}"
export AWS_ENDPOINT_URL="${AWS_ENDPOINT_URL:-http://localhost:4566}"

set +a
echo ">> lab env loaded (TF_WHO=${TF_WHO}, AIVEN_HOST=${AIVEN_HOST})"
