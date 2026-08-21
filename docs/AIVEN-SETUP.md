# Aiven MySQL setup (Assignment 2)

The managed database is **Aiven MySQL**, not LocalStack RDS. LocalStack only hosts Secrets Manager + EC2 for this lab.

## Steps

1. Go to [https://aiven.io](https://aiven.io) and sign up for a **free personal** account (no credit card).

2. **Create service** → **MySQL** → **Free** plan → create. Wait until status is **Running**.

3. On the service page, copy:
   - **Host**
   - **Port**
   - **User** (usually `avnadmin`)
   - **Password**
   - Download **CA certificate** (optional but recommended for VERIFY_CA)

4. **Local machine / Codespace** — never commit these:

   ```bash
   mkdir -p secrets
   # Save downloaded CA as secrets/aiven-ca.pem

   export LOCALSTACK_AUTH_TOKEN="..."
   export AIVEN_HOST="YOUR_HOST.a.aivencloud.com"
   export AIVEN_PORT=YOUR_PORT
   export AIVEN_PASSWORD="YOUR_PASSWORD"
   export AIVEN_USER=avnadmin
   export AIVEN_DB=capacity_lab
   export AIVEN_CA_PATH="$PWD/secrets/aiven-ca.pem"
   ```

   Or: `cp .env.local.example .env.local` and fill it, then `source scripts/load-lab-env.sh`.

5. **GitHub Actions secrets** (your individual repo):

   | Secret | Value |
   |--------|--------|
   | `LOCALSTACK_AUTH_TOKEN` | LocalStack Hobby token |
   | `AIVEN_HOST` | Aiven hostname |
   | `AIVEN_PORT` | Aiven port |
   | `AIVEN_PASSWORD` | Aiven password |
   | `AIVEN_USER` | optional (`avnadmin`) |
   | `AIVEN_DB` | optional (`capacity_lab`) |

## Notes

- **One free MySQL per account** — use your own Aiven login; do not share.
- Service **sleeps when idle** — open the Aiven console before `make up`.
- `make up` maps `AIVEN_*` → `TF_VAR_db_*` and seed creates `capacity_lab` if needed.
- After `tflocal apply`, credentials are in **Secrets Manager**; the app reads `DB_SECRET_ARN` at boot (C3).
- App TLS: VERIFY_CA when `AIVEN_CA_PATH` is set; otherwise REQUIRED (`rejectUnauthorized: false`) like the group platform.
