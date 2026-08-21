# C4 — health probes

```bash
./scripts/capture-readyz-degraded.sh
```

Expect:

1. Break Secrets Manager secret / stop Aiven → `/readyz` 503, `/healthz` still 200
2. Restore → `/readyz` 200
3. Save bodies in this folder
