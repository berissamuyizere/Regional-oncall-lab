# Gate evidence (C5)

Three tools, three deliberately red PRs, then a fix commit each.

| Gate | Red PR | Scanner output | Fix commit |
|------|--------|----------------|------------|
| gitleaks | _link_ | `gitleaks.json` | _sha_ |
| trivy config | _link_ | `trivy-config.json` | _sha_ |
| zizmor | _link_ | `zizmor.txt` | _sha_ |

## What each gate does NOT catch

- **gitleaks:** secrets below entropy/rule threshold; credentials that never enter git.
- **trivy config:** runtime drift; LocalStack ignoring custom SGs.
- **zizmor:** a malicious commit already at a pinned SHA.

Open PRs against this individual repo; scanner CI (`.github/workflows/ci.yml`) must go red, then fix. Attach scanner outputs in this folder.

Full LocalStack apply/seed runs locally via `make up` (or on the group golden pipeline) — not required in this repo’s Actions.
