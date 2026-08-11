# evidence/

Notes and outputs from the lab runs (k6, EXPLAIN, docker stats, locks, etc.).

Grafana screenshots:
- `grafana-idle.png` / `grafana-baseline-quiet.png` — quiet system
- `grafana-OPS-2201-search-load.png` — search load (~600 rps)
- `grafana-OPS-2202-surge.png` — `/api/patients/recent` surge
- `grafana-OPS-2203-admit-load.png` — admit load (latency spike on admit)
- `grafana-OPS-2204-export-latency.png` — export latency climb after load

Grafana: http://localhost:3001
