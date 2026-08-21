#!/usr/bin/env bash
# =============================================================================
# scripts/seed.sh — C2: schema + 10k patients onto Aiven MySQL via mysqldump
# -----------------------------------------------------------------------------
# Credentials come from Secrets Manager (never from git).
# Ubuntu CI installs MariaDB as `mysql` — it rejects MySQL's --ssl-mode flags.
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
need python3

if [[ ! -d "${TF_DIR}" ]]; then
  echo "FAIL: no Terraform root at ${TF_DIR}" >&2
  exit 1
fi

mkdir -p "${EVIDENCE}"
exec > >(tee -a "${EVIDENCE}/seed.log") 2>&1

echo ">> reading Terraform outputs from ${TF_DIR}"
if command -v tflocal >/dev/null 2>&1; then
  SECRET_ARN="$(tflocal -chdir="${TF_DIR}" output -raw secret_arn)"
else
  SECRET_ARN="$(terraform -chdir="${TF_DIR}" output -raw secret_arn)"
fi

echo ">> fetching DB credentials from Secrets Manager ${SECRET_ARN}"
CREDS_JSON="$(awslocal secretsmanager get-secret-value \
  --secret-id "${SECRET_ARN}" --query SecretString --output text)"
DB_USER="$(echo "${CREDS_JSON}" | jq -r '.username // empty')"
DB_PASS="$(echo "${CREDS_JSON}" | jq -r '.password // empty')"
ENDPOINT="$(echo "${CREDS_JSON}" | jq -r '.host // empty')"
PORT="$(echo "${CREDS_JSON}" | jq -r '.port // empty')"
DB_NAME="$(echo "${CREDS_JSON}" | jq -r '.dbname // empty')"
unset CREDS_JSON

# Parse host:port / URI mistakes from Secrets Manager / pasted AIVEN_HOST.
parsed="$(
  RAW_HOST="${ENDPOINT}" RAW_PORT="${PORT}" python3 - <<'PY'
import os, socket, sys
from urllib.parse import urlparse

raw_host = os.environ.get("RAW_HOST", "")
raw_port = os.environ.get("RAW_PORT", "")
host = raw_host.strip().strip('"').strip("'")
port = str(raw_port).strip().strip('"').strip("'")

if "://" in host:
    u = urlparse(host)
    host = u.hostname or ""
    if u.port:
        port = str(u.port)

if host.count(":") == 1 and not host.startswith("["):
    h, p = host.rsplit(":", 1)
    if p.isdigit():
        host, port = h, p

host = host.strip().split("/")[0]
port = port.strip()

def shape():
    return (
        f"host_len={len(host)} dots={host.count('.')} space={int(' ' in host)} "
        f"slash={int('/' in raw_host)} scheme={int('://' in raw_host)} "
        f"looks_aiven={int(host.endswith(('.aivencloud.com', '.aiven.io')))} "
        f"port={port!r} port_digits={port.isdigit()}"
    )

if not host or host in {"null", "None", "undefined"}:
    print(f"FAIL: Secrets Manager host is empty after parse ({shape()})", file=sys.stderr)
    sys.exit(2)
if not port.isdigit():
    print(f"FAIL: Secrets Manager port is not a number ({shape()})", file=sys.stderr)
    sys.exit(2)

try:
    socket.getaddrinfo(host, int(port), type=socket.SOCK_STREAM)
except socket.gaierror as err:
    print(f"FAIL: AIVEN_HOST does not resolve in DNS ({err}; {shape()})", file=sys.stderr)
    print(
        "Set GitHub secret AIVEN_HOST to the Aiven Host field only "
        "(e.g. mysql-….a.aivencloud.com), not the Service URI, not host:port.",
        file=sys.stderr,
    )
    sys.exit(1)

print(host)
print(port)
PY
)" || exit 1
ENDPOINT="$(echo "${parsed}" | sed -n '1p')"
PORT="$(echo "${parsed}" | sed -n '2p')"
echo ">> Aiven DNS resolved (port=${PORT})"

# Prefer secrets/aiven-ca.pem (group convention) then .aiven/ca.pem
if [[ -z "${AIVEN_CA_PATH:-}" ]]; then
  if [[ -f "${ROOT}/secrets/aiven-ca.pem" ]]; then
    AIVEN_CA_PATH="${ROOT}/secrets/aiven-ca.pem"
  elif [[ -f "${ROOT}/.aiven/ca.pem" ]]; then
    AIVEN_CA_PATH="${ROOT}/.aiven/ca.pem"
  fi
fi

# Ubuntu CI `mysql-client` is MariaDB — it does not support --ssl-mode.
echo ">> mysql client: $(mysql --version)"
ssl_args=()
if mysql --help 2>/dev/null | grep -q -- '--ssl-mode'; then
  if [[ -n "${AIVEN_CA_PATH:-}" ]]; then
    if [[ ! -f "${AIVEN_CA_PATH}" ]]; then
      echo "FAIL: AIVEN_CA_PATH=${AIVEN_CA_PATH} is not a file" >&2
      exit 1
    fi
    ssl_args=(--ssl-mode=VERIFY_CA --ssl-ca="${AIVEN_CA_PATH}")
    echo ">> TLS: MySQL --ssl-mode=VERIFY_CA with ${AIVEN_CA_PATH}"
  else
    ssl_args=(--ssl-mode=REQUIRED)
    echo ">> TLS: MySQL --ssl-mode=REQUIRED"
  fi
else
  if [[ -n "${AIVEN_CA_PATH:-}" ]]; then
    if [[ ! -f "${AIVEN_CA_PATH}" ]]; then
      echo "FAIL: AIVEN_CA_PATH=${AIVEN_CA_PATH} is not a file" >&2
      exit 1
    fi
    ssl_args=(--ssl --ssl-verify-server-cert --ssl-ca="${AIVEN_CA_PATH}")
    echo ">> TLS: MariaDB --ssl --ssl-verify-server-cert with ${AIVEN_CA_PATH}"
  else
    ssl_args=(--ssl)
    echo ">> TLS: MariaDB --ssl (set AIVEN_CA_PATH for VERIFY_CA)"
  fi
fi

redact() {
  local s
  s="$(cat)"
  s="${s//"${DB_PASS}"/***}"
  s="${s//"${ENDPOINT}"/***}"
  printf '%s' "${s}"
}

mysql_aiven() {
  mysql -h "${ENDPOINT}" -P "${PORT}" -u "${DB_USER}" -p"${DB_PASS}" \
    --connect-timeout=20 "${ssl_args[@]}" "$@"
}

echo ">> probing TCP ${ENDPOINT}:${PORT}"
if timeout 15 bash -c "echo >/dev/tcp/${ENDPOINT}/${PORT}" 2>/tmp/aiven.tcp.err; then
  echo ">> TCP is open (service reachable; mysql failure would be TLS/auth, not sleep)"
else
  echo ">> TCP not open yet (free plan may be powered off). last: $(redact </tmp/aiven.tcp.err)"
fi

echo ">> waiting for Aiven ${ENDPOINT}:${PORT} as ${DB_USER} ..."
awake=0
last_err=""
for i in $(seq 1 72); do
  if last_err="$(mysql_aiven -e "SELECT 1" 2>&1)"; then
    awake=1
    break
  fi
  if [[ $((i % 6)) -eq 1 ]]; then
    echo ">> try ${i}/72: $(echo "${last_err}" | redact | tr '\n' ' ')"
  fi
  sleep 10
done
if [[ "${awake}" -ne 1 ]]; then
  echo "FAIL: Aiven never accepted SELECT 1 on ${ENDPOINT}:${PORT} as ${DB_USER}." >&2
  echo "      last mysql: $(echo "${last_err}" | redact)" >&2
  echo "      If TCP closed: wake the service in the Aiven console." >&2
  echo "      If TCP open: check AIVEN_PASSWORD / AIVEN_PORT in Actions secrets." >&2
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
