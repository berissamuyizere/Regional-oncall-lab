# Assignment 2 — finish checklist (berissamuyizere)

Group `develop` is complete (Aiven data, no ALB, golden CI, Aiven seed). This individual repo now composes those modules.

## Done in this workspace (ready to commit)

- [x] App: Secrets Manager boot, `/healthz` `/readyz` `/debug/secret-source`, Aiven TLS
- [x] Terraform root `terraform/envs/berissa/` → group `develop` modules
- [x] Makefile / seed / verify aligned with group (AIVEN_* → TF_VAR_*)
- [x] C5 scanner CI (gitleaks / trivy / zizmor / image scan) — deploy is group + local `make up`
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

1. Commit + push → C5 scanner CI should go green on `main`
2. Capture evidence folders + 3 red gate PRs (against this repo’s scanner CI)
3. Incident replay + Loom
4. Submit individual repo + group repo + Loom

## Local / Aiven secrets (for `make up`, not required by CI anymore)

| Secret / env | Required for |
|--------------|--------------|
| `LOCALSTACK_AUTH_TOKEN` | local `make up` |
| `AIVEN_HOST` / `AIVEN_PORT` / `AIVEN_PASSWORD` | local `make up` |
| `AIVEN_USER` / `AIVEN_DB` | optional |
