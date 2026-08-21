# C7 — incident replay on the rehosted stack

Run after `make up` + `make verify`:

```bash
./scripts/run-incident-replay.sh
```

Capture:

- k6 output for one OPS-220x incident
- Prometheus alert firing screenshot
- Loom (3–5 min) walking one incident end-to-end on LocalStack + Aiven
