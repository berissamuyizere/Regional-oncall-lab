#!/usr/bin/env bash
# =============================================================================
# scripts/seed.sh — C2: schema + 10k patients onto Aiven MySQL via mysqldump
# -----------------------------------------------------------------------------
# Credentials come from Secrets Manager (never from git). Optional AIVEN_CA_PATH
# for VERIFY_CA; otherwise REQUIRED TLS. Retries while free-plan Aiven wakes.
# =============================================================================
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TF_DIR="${TF_DIR:-${ROOT}/terraform/envs/${TF_WHO:-berissa}}"
ROW_COUNT="${ROW_COUNT:-10000}"
EVIDENCE="${ROOT}/evidence/02-data"
SRC_NAME="seed-src-$$"

: "${LOCALSTACK_AUTH_TOKEN:?export LOCALSTACK_AUTH_TOKEN}"
export AWS_ACCESS_KEY_ID="${AWS_ACCESS_KEY_ID:-test}"
export AWS_SECRET_ACCESS_KEY="${AWS_SECRET_ACCESS_KEY:-test}"
export AWS_DEFAULT_REGION="${AWS_DEFAULT_REGION:-us-east-1}"

need() { command -v "$1" >/dev/null 2>&1 || { echo "FAIL: $1 not on PATH" >&2; exit 1; }; }
need awslocal
need jq
need mysql
need docker

if [[ ! -d "${TF_DIR}" ]]; then
  echo "FAIL: no Terraform root at ${TF_DIR}" >&2
  exit 1
fi

mkdir -p "${EVIDENCE}"
exec > >(tee -a "${EVIDENCE}/seed.log") 2>&1

echo ">> reading Terraform outputs from ${TF_DIR}"
pushd "${TF_DIR}" >/dev/null
SECRET_ARN="$(terraform output -raw secret_arn 2>/dev/null || tflocal output -raw secret_arn)"
popd >/dev/null

echo ">> fetching DB credentials from Secrets Manager ${SECRET_ARN}"
CREDS_JSON="$(awslocal secretsmanager get-secret-value \
  --secret-id "${SECRET_ARN}" --query SecretString --output text)"
DB_USER="$(echo "${CREDS_JSON}" | jq -r .username)"
DB_PASS="$(echo "${CREDS_JSON}" | jq -r .password)"
ENDPOINT="$(echo "${CREDS_JSON}" | jq -r .host)"
PORT="$(echo "${CREDS_JSON}" | jq -r .port)"
DB_NAME="$(echo "${CREDS_JSON}" | jq -r .dbname)"
unset CREDS_JSON

# Prefer secrets/aiven-ca.pem (group convention) then .aiven/ca.pem
if [[ -z "${AIVEN_CA_PATH:-}" ]]; then
  if [[ -f "${ROOT}/secrets/aiven-ca.pem" ]]; then
    AIVEN_CA_PATH="${ROOT}/secrets/aiven-ca.pem"
  elif [[ -f "${ROOT}/.aiven/ca.pem" ]]; then
    AIVEN_CA_PATH="${ROOT}/.aiven/ca.pem"
  fi
fi

ssl_args=()
if [[ -n "${AIVEN_CA_PATH:-}" ]]; then
  if [[ ! -f "${AIVEN_CA_PATH}" ]]; then
    echo "FAIL: AIVEN_CA_PATH=${AIVEN_CA_PATH} is not a file" >&2
    exit 1
  fi
  ssl_args=(--ssl-mode=VERIFY_CA --ssl-ca="${AIVEN_CA_PATH}")
  echo ">> TLS: VERIFY_CA with ${AIVEN_CA_PATH}"
else
  ssl_args=(--ssl-mode=REQUIRED)
  echo ">> TLS: REQUIRED (set AIVEN_CA_PATH for VERIFY_CA)"
fi

mysql_aiven() {
  mysql -h "${ENDPOINT}" -P "${PORT}" -u "${DB_USER}" -p"${DB_PASS}" \
    --connect-timeout=20 "${ssl_args[@]}" "$@"
}

echo ">> waiting for Aiven ${ENDPOINT}:${PORT} (free plan sleeps when idle) ..."
awake=0
for _ in $(seq 1 36); do
  if mysql_aiven -e "SELECT 1" >/dev/null 2>&1; then
    awake=1
    break
  fi
  sleep 5
done
if [[ "${awake}" -ne 1 ]]; then
  echo "FAIL: Aiven never answered. Open the service in the Aiven console to wake it, then retry." >&2
  exit 1
fi
echo ">> Aiven is up"
echo ">> ensuring database ${DB_NAME} exists"
mysql_aiven -e "CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\`;"

cleanup() {
  docker rm -f "${SRC_NAME}" >/dev/null 2>&1 || true
  rm -f /tmp/capacity_lab.dump.sql
}
trap cleanup EXIT

echo ">> starting throwaway mysql:8.0 to generate a mysqldump (ROW_COUNT=${ROW_COUNT})"
docker run --rm -d --name "${SRC_NAME}" \
  -e MYSQL_ROOT_PASSWORD=labpassword \
  -e MYSQL_DATABASE=capacity_lab \
  mysql:8.0 \
  --default-authentication-plugin=mysql_native_password >/dev/null

echo ">> waiting for throwaway MySQL ..."
for _ in $(seq 1 60); do
  if docker exec "${SRC_NAME}" mysqladmin ping -plabpassword --silent >/dev/null 2>&1; then
    break
  fi
  sleep 2
done
docker exec "${SRC_NAME}" mysqladmin ping -plabpassword --silent >/dev/null \
  || { echo "FAIL: throwaway MySQL never became ready"; exit 1; }

echo ">> loading schema + ${ROW_COUNT} patients into throwaway MySQL"
docker exec -e MYSQL_HOST=127.0.0.1 \
  -e MYSQL_PORT=3306 \
  -e MYSQL_USER=root \
  -e MYSQL_PASSWORD=labpassword \
  -e MYSQL_DATABASE=capacity_lab \
  -e ROW_COUNT="${ROW_COUNT}" \
  -i "${SRC_NAME}" bash < "${ROOT}/data-seed/seed.sh"
docker exec -i "${SRC_NAME}" mysql -uroot -plabpassword capacity_lab \
  < "${ROOT}/data-seed/01-fixes.sql"

echo ">> mysqldump throwaway → /tmp/capacity_lab.dump.sql"
docker exec "${SRC_NAME}" mysqldump -uroot -plabpassword \
  --single-transaction --routines --triggers capacity_lab \
  > /tmp/capacity_lab.dump.sql

echo ">> restoring dump into Aiven ${ENDPOINT}:${PORT}/${DB_NAME} as ${DB_USER} (TLS)"
mysql_aiven "${DB_NAME}" < /tmp/capacity_lab.dump.sql

echo ">> row counts (C2 evidence)"
{
  echo "# captured $(date -u +%Y-%m-%dT%H:%M:%SZ) ROW_COUNT=${ROW_COUNT}"
  mysql_aiven "${DB_NAME}" -N -e "
    SELECT CONCAT('patients=', COUNT(*)) FROM patients;
    SELECT CONCAT('hospitals=', COUNT(*)) FROM hospitals;
  "
} | tee "${EVIDENCE}/row-counts.txt"

PATIENTS="$(awk -F= '/^patients=/{print $2}' "${EVIDENCE}/row-counts.txt")"
if [[ -z "${PATIENTS}" || "${PATIENTS}" -lt "${ROW_COUNT}" ]]; then
  echo "FAIL: expected ${ROW_COUNT} patients, got ${PATIENTS:-<empty>}" >&2
  exit 1
fi

echo ">> seed complete — ${PATIENTS} patients in Aiven ${DB_NAME}"
unset DB_PASS
