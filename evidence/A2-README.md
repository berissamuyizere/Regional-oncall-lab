# A2 evidence — Aiven MySQL + LocalStack EC2

| Folder | What to capture |
|--------|-----------------|
| `01-iac/` | `make up` / `make down`, empty `plan-after-apply.txt` |
| `02-data/` | `scripts/seed.sh` → 10,000 patients in **Aiven** (`row-counts.txt`) |
| `03-secrets/` | gitleaks clean, user-data has ARN not password, boot.log |
| `04-health/` | readyz 503 when SM secret broken, then recovery |
| `05-gates/` | 3 PR links that went **red** |
| `06-observability/` | alerts + Grafana panels |
| `07-incidents/` | k6 replay + alert proof |

Database is **Aiven** (real MySQL + TLS). Secrets Manager on **LocalStack** holds the envelope only.
