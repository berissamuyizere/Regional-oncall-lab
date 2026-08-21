# Assignment 2 — finish checklist (berissamuyizere)

Group `develop` is complete (Aiven data, no ALB, golden CI, Aiven seed). This individual repo now composes those modules.

## Done in this workspace (ready to commit)

- [x] App: Secrets Manager boot, `/healthz` `/readyz` `/debug/secret-source`, Aiven TLS
- [x] Terraform root `terraform/envs/berissa/` → group `develop` modules
- [x] Makefile / seed / verify aligned with group (AIVEN_* → TF_VAR_*)
- [x] Golden CI (`.github/workflows/pr.yml` + `ci.yml`)
- [x] `CONTRIBUTIONS.md` with authored PRs #2 #4 #6 + reviews
- [x] `FIDELITY.md`, `REHOSTING-INDIVIDUAL.md`, evidence scaffolding

## You still run on Codespace / Linux (needs Docker + secrets)

```bash
cp .env.local.example .env.local   # fill AIVEN_* + LOCALSTACK_AUTH_TOKEN
mkdir -p secrets && # save CA as secrets/aiven-ca.pem
source scripts/load-lab-env.sh
./scripts/finish-a2-stack.sh
```

Then:

1. Commit + push (when you ask) → CI `deploy-and-verify` on `main`
2. Capture evidence folders + 3 red gate PRs
3. Incident replay + Loom
4. Submit individual repo + group repo + Loom

## GitHub secrets checklist

| Secret | Required |
|--------|----------|
| `LOCALSTACK_AUTH_TOKEN` | yes |
| `AIVEN_HOST` | yes |
| `AIVEN_PORT` | yes |
| `AIVEN_PASSWORD` | yes |
| `AIVEN_USER` | optional (`avnadmin`) |
| `AIVEN_DB` | optional (`capacity_lab`) |
| `AIVEN_CA_PEM` | optional (app uses TLS REQUIRED without it) |
