# SCARS.md

## OPS-2201 — Patient search slow at shift change

- **S — Symptom:** 200 VUs on `/api/patients/search?lastName=Smith` → p95 17.83 s (baseline recent p95 4.46 ms). Alone it felt fine (~69 ms).
- **C — Cause:** No index on `last_name` (full scan). Also returned 10k rows with notes (~3.5 MB each). Under 200 VUs with pool=2, Little's Law gave W ≈ 200/17 ≈ 12 s wait. Bystander `/recent` stayed fast — search-only blast radius.
- **A — Action:** Added `idx_patients_last_name`. Search selects lean columns + `LIMIT 100`.
- **R — Result:** p95 17.83 s → 211 ms; RPS 17 → 1069; payload 3.5 MB → 15 KB.
- **Scar / lesson:** Index necessary but not sufficient — measure payload size and re-run k6 after every partial fix. Alert on search p95 + rows examined.
- **Evidence:** `evidence/OPS-2201-*`, `evidence/grafana-OPS-2201-search-load.png`

## OPS-2202 — Whole app freezes, DB idle

- **S — Symptom:** 2000 VUs on `/api/patients/recent` → p95 1.74 s. MySQL barely busy (`Threads_running` ≈ 2).
- **C — Cause:** `connectionLimit: 2` — requests queued in the app. Needed N ≈ λ·W = 2000×0.004 ≈ 8 slots; only 2 existed.
- **A — Action:** Raised pool to 50. Added bounded in-flight gate (`MAX_INFLIGHT=250`) returning 503 when overloaded.
- **R — Result:** p95 1.74 s → 624 ms (pool only); with load-shedding at 2000 VUs, 73.5% fast 503s, successful p95 264 ms.
- **Scar / lesson:** Idle DB + slow app = client-side bottleneck. Size the pool from math, then add backpressure at the edge. Alert when cheap routes are slow and DB threads are low.
- **Evidence:** `evidence/OPS-2202-*`, `evidence/grafana-OPS-2202-surge.png`

## OPS-2203 — Admissions fail under load

- **S — Symptom:** 500 VUs admitting to hospital 1 → 78.4% `ER_LOCK_WAIT_TIMEOUT`, p95 51.3 s. Only ~2 successful admits/s.
- **C — Cause:** Row lock held during 500 ms `notifyBedRegistry()` inside the transaction. Max throughput = 1/0.5 = 2/s on one hot row.
- **A — Action:** Atomic bed update, commit, release connection, notify after transaction.
- **R — Result:** Errors 78.4% → 0%; successful RPS ~2 → 218; p95 51.3 s → 2.37 s.
- **Scar / lesson:** Never hold a row lock across network I/O. Alert on lock wait timeouts.
- **Evidence:** `evidence/OPS-2203-*`, `evidence/grafana-OPS-2203-admit-load.png`

## OPS-2204 — Nightly export restarts the service

- **S — Symptom:** 50 VUs on `/api/patients/export` → 100% failures, RestartCount to 10, OOM.
- **C — Cause:** O(N) memory — 50 × ~15 MB ≈ 750 MB needed vs 160 MB limit.
- **A — Action:** Stream rows (`highWaterMark: 100`) + cap concurrent exports at 3 (`503 EXPORT_BUSY`).
- **R — Result:** Restarts 10 → 0; peak mem ~121/160 MB; timeouts 10.5% → fast 503s on excess callers.
- **Scar / lesson:** Stream to bound per-request memory; cap concurrent heavy ops to bound total load. Alert on RSS and restart rate.
- **Evidence:** `evidence/OPS-2204-*`, `evidence/grafana-OPS-2204-export-latency.png`
