# SCARS.md

## OPS-2201 — Patient search slow at shift change

- **S — Symptom:** 200 VUs on `/api/patients/search?lastName=Smith` → p95 17.83 s (baseline recent p95 4.46 ms). Alone it felt fine (~69 ms).
- **C — Cause:** No index on `last_name` (full scan, ~100k rows examined). Also returned 10k rows with notes (~3.5 MB each), so it stayed slow even after indexing.
- **A — Action:** Added `idx_patients_last_name`. Search now selects fewer columns and `LIMIT 100`.
- **R — Result:** p95 17.83 s → 211 ms; RPS 17 → 1069; payload 3.5 MB → 15 KB.
- **Scar / lesson:** Check EXPLAIN, but also check response size. Alert on search p95 and rows examined.
- **Evidence:** `evidence/OPS-2201-*`

## OPS-2202 — Whole app freezes, DB idle

- **S — Symptom:** 2000 VUs on `/api/patients/recent` → p95 1.74 s. MySQL barely busy (`Threads_running` ≈ 2).
- **C — Cause:** `connectionLimit: 2` — requests queued in the app waiting for a DB connection.
- **A — Action:** Raised pool to 50 (`connectionLimit` / `maxIdle`).
- **R — Result:** p95 1.74 s → 624 ms; median 1.68 s → 348 ms. RPS still ~1.2k after that (hit another limit).
- **Scar / lesson:** Idle DB + slow API often means the pool. Don’t grow the pool forever. Alert when cheap routes are slow and DB threads are low.
- **Evidence:** `evidence/OPS-2202-*`

## OPS-2203 — Admissions fail under load

- **S — Symptom:** 500 VUs admitting to hospital 1 → 78.4% `ER_LOCK_WAIT_TIMEOUT`, p95 51.3 s. Only ~2 successful admits/s.
- **C — Cause:** Transaction held the hospital row lock during the 500 ms registry call. Max throughput ≈ 1/0.5 = 2/s.
- **A — Action:** Atomic bed update, commit, release connection, then notify outside the transaction.
- **R — Result:** Errors 78.4% → 0%; successful RPS ~2 → 218; p95 51.3 s → 2.37 s.
- **Scar / lesson:** Don’t do slow network calls inside a transaction. Alert on lock wait timeouts.
- **Evidence:** `evidence/OPS-2203-*`

## OPS-2204 — Nightly export restarts the service

- **S — Symptom:** 50 VUs on `/api/patients/export` → 100% failures, RestartCount to 10, OOM.
- **C — Cause:** Loading all patients into memory at once (~15 MB+ per request × concurrency) past the 160 MB limit.
- **A — Action:** Stream rows to the response instead of buffering everything.
- **R — Result:** Restarts 10 → 0; peak mem ~121/160 MB; heap ~33 MB; errors 100% → 10.5% (timeouts, not OOMs).
- **Scar / lesson:** Big exports need streaming or paging. Alert on memory and restart rate.
- **Evidence:** `evidence/OPS-2204-*`
