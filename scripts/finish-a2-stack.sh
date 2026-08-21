#!/usr/bin/env bash
# One-shot local/Codespace path after secrets are in the environment.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}"

if [[ -f "${ROOT}/.env.local" ]]; then
  # shellcheck source=/dev/null
  set -a; source "${ROOT}/.env.local"; set +a
fi

: "${LOCALSTACK_AUTH_TOKEN:?export LOCALSTACK_AUTH_TOKEN}"
: "${AIVEN_HOST:?export AIVEN_HOST}"
: "${AIVEN_PORT:?export AIVEN_PORT}"
: "${AIVEN_PASSWORD:?export AIVEN_PASSWORD}"

export TF_WHO="${TF_WHO:-berissa}"
export AIVEN_CA_PATH="${AIVEN_CA_PATH:-${ROOT}/secrets/aiven-ca.pem}"

SHA12="$(git rev-parse --short=12 HEAD)"
AMI_TAG="localstack-ec2/app:ami-${SHA12}"
echo ">> building ${AMI_TAG}"
docker build -t "${AMI_TAG}" ./api
export TF_VAR_app_ami_id="ami-${SHA12}"

echo ">> make up"
make up TF_WHO="${TF_WHO}"

echo ">> make verify"
make verify TF_WHO="${TF_WHO}" APP_URL="${APP_URL:-}"

echo ">> done — check evidence/01-iac and evidence/02-data"
