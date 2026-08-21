# Assignment 2 — Individual rehost (Aiven MySQL + LocalStack)

Group platform: [regional-health-platform](https://github.com/akezasaloi/regional-health-platform) (`develop`)

**Database:** MySQL on **[Aiven](https://aiven.io)** (free). Terraform `modules/data` only writes the connection envelope to **LocalStack Secrets Manager**. App runs on LocalStack EC2 (no ALB — Hobby 501s ELBv2). **No ECR** — image built/scanned in CI, tagged `localstack-ec2/app:ami-<sha12>`.

## 1. Prerequisites (secrets already in GitHub)

Confirm repo secrets on `Regional-oncall-lab`:

| Secret | Purpose |
|--------|---------|
| `LOCALSTACK_AUTH_TOKEN` | Hobby LocalStack |
| `AIVEN_HOST` / `AIVEN_PORT` / `AIVEN_PASSWORD` | Aiven MySQL |
| `AIVEN_USER` | optional, default `avnadmin` |
| `AIVEN_DB` | optional, default `capacity_lab` |

Locally:

```bash
export LOCALSTACK_AUTH_TOKEN=...
export AIVEN_HOST=... AIVEN_PORT=... AIVEN_PASSWORD=...
mkdir -p secrets
# download CA → secrets/aiven-ca.pem
export AIVEN_CA_PATH=$PWD/secrets/aiven-ca.pem
```

Wake **`regional-health-berissa`** in the Aiven console before `make up`.

## 2. Stand the stack

```bash
# Build image LocalStack EC2 discovers by tag; Terraform wants ami-<12hex>
SHA12=$(git rev-parse --short=12 HEAD)
docker build -t "localstack-ec2/app:ami-${SHA12}" ./api
export TF_VAR_app_ami_id="ami-${SHA12}"

make up TF_WHO=berissa
make verify TF_WHO=berissa
# If needed: APP_URL=http://127.0.0.1:3000 make verify
```

## 3. Implemented here

| Item | Location |
|------|----------|
| Secrets Manager boot + Aiven TLS | `api/secrets.js`, `api/database.js` |
| Health probes | `/healthz`, `/readyz`, `/debug/secret-source` |
| Terraform root | `terraform/envs/berissa/` → group `develop` modules |
| Seed / verify / Makefile | mirrors group C1/C2/C8 |
| Golden CI | `.github/workflows/ci.yml` — C5 scanners only (deploy is group + local `make up`) |
| Group contributions | `CONTRIBUTIONS.md` |
| Fidelity notes | `FIDELITY.md` |

## 4. Evidence still captured on your machine / Codespace

| Folder | Capture |
|--------|---------|
| `evidence/01-iac/` | from `make up` |
| `evidence/02-data/` | `seed.log`, `row-counts.txt` |
| `evidence/04-health/` | `./scripts/capture-readyz-degraded.sh` |
| `evidence/05-gates/` | 3 red PRs (gitleaks / trivy / zizmor) |
| `evidence/07-incidents/` | k6 replay + alerts + Loom |

## Right-sizing

| Resource | Choice | Why |
|----------|--------|-----|
| MySQL | Aiven Free | Real managed MySQL + TLS |
| EC2 | `t3.small` (module) | IaC label; Codespace is real HW |
| App memory | `--memory=512m` | OPS-2204 OOM band |

## OIDC (E2)

Trust `sub` to `repo:berissamuyizere/Regional-oncall-lab:ref:refs/heads/main` only.
