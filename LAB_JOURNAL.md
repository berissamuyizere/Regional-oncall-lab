# Lab Journal — Regional Health

**Engineer:** berissamuyizere  
**Date:** 2026-08-11 (revised 2026-08-17 per review feedback)

Group breakdown: [PHASE1_GROUP_BREAKDOWN.md](./PHASE1_GROUP_BREAKDOWN.md)  
Evidence: [evidence/](./evidence/) · Scars: [SCARS.md](./SCARS.md)

---

## Baseline

`k6 run load-tests/00-baseline.js`

| Metric | Value |
|--------|-------|
| RPS | 49.64 |
| p50 / p95 / p99 | 1.71 ms / 4.46 ms / ~130 ms |
| Error rate | 0.00% |
| Heap used | ~20.4 MB |

Schema: 100k patients, no index on `last_name` at start.  
Evidence: `evidence/00-baseline-k6.txt`, `evidence/00-schema-baseline.txt`

### SLO targets (control group for every incident)

| SLO | Target | Baseline (recent @ 50 VUs) |
|-----|--------|----------------------------|
| p95 latency | < 300 ms on interactive routes | 4.46 ms ✓ |
| Error rate | < 1% under steady load | 0% ✓ |
| Availability | no process restarts / OOM | 0 restarts ✓ |
| Blast radius | bystander routes stay within SLO during an incident | tested per ticket (see 2201) |

These are the bars I compare every reproduction against — not adjectives.

---

## OPS-2201 — Patient search

`k6 run load-tests/reproduce-OPS-2201.js`

### Hypothesis
Missing index on `last_name` → full table scan. Kill-test: `EXPLAIN ANALYZE`.

### Observation
- `EXPLAIN`: `access_type=ALL`, ~98,191 rows examined, 10,000 Smith matches
- Isolated curl: **69 ms**, response **3,636,195 bytes (~3.5 MB)** — `SELECT *` including TEXT `notes`
- Under 200 VUs (before fix): p95 **17.83 s**, RPS **17.3**, errors **0%**
- After index only: EXPLAIN → index lookup, but k6 p95 still **~16.7 s**

**Bystander probe (blast radius):** Does the search storm hurt unrelated routes? Run `./scripts/bystander-probe.sh` — it captures baseline → storm → bystander curls → recovery in `evidence/OPS-2201-bystander-recent.txt`.

| Probe | Before fix (broken search, pool=2) | After fix (lean search, pool=50) |
|-------|-------------------------------------|-----------------------------------|
| Search p95 under 200 VUs | 17.83 s | 211 ms (`evidence/OPS-2201-k6-after.txt`) |
| `/recent` isolated | 4.46 ms p95 baseline | 4.46 ms p95 baseline |
| `/recent` during search storm | **Inferred:** DB not globally wedged — `Threads_running ≈ 2` in `evidence/grafana-idle.png` vs search panel; with pool=2, heavy search would also queue other routes | **Measured:** 10 curl probes during 200-VU storm — see evidence file for HTTP codes and latency |
| DB global outage? | No — search-specific access path + payload | No |

**How to read the evidence file:** Each line shows `HTTP <code> time_total=<seconds>`. Bystander probes should be **HTTP 200** and **≤ 300 ms**. If you see **HTTP 503** with ~0.12 s, that is the global `MAX_INFLIGHT` gate (load shedding for OPS-2202), not search blast radius — rebuild with `MAX_INFLIGHT=500` in `docker-compose.yml` and re-run the script.

Before fix, I did not capture direct curl probes during the storm (only k6 on search). The DB-idle Grafana panel plus low `Threads_running` support “not a global DB outage”; the 2-connection pool could still stall `/recent` behind slow search responses.

| Metric | Under load (before) | vs baseline |
|--------|---------------------|-------------|
| p95 | 17.83 s | ≫ 4.46 ms |
| RPS | 17.3 | — |
| Payload / req | ~3.5 MB | recent ~tens of KB |

Evidence: `evidence/OPS-2201-explain-before.txt`, `evidence/OPS-2201-k6-before.txt`

### Root cause & capacity math

**Mechanism 1 — missing index:** equality on `last_name` with no B-tree → full scan of ~100k rows per request.

**Mechanism 2 — unbounded payload:** 10,000 Smith rows × ~363 bytes/row (with notes) ≈ **3.5 MB/response**. Even with an index, each request still materializes and serializes that payload.

**Mechanism 3 — pool queueing:** `connectionLimit = 2`. Under 200 VUs, Little's Law on the app tier:

```
L ≈ λ × W
Measured under load: λ ≈ 17 req/s, many requests still in flight → L ≈ 200 waiting/active
If each connection is busy ~12 s shipping 3.5 MB:
  W ≈ L / λ ≈ 200 / 17 ≈ 12 s  (matches observed p95 order of magnitude)
```

**Per-row estimate (after fix):** lean row ≈ 150 B → 100 rows × 150 B ≈ **15 KB** (measured ~15,175 bytes).

### Fix & verify
1. `KEY idx_patients_last_name (last_name)` in schema/seed  
2. Lean projection + `LIMIT 100` in `api/server.js`

**After:** p95 **211 ms**, RPS **1069**, payload **~15 KB** (~**85×** latency, **62×** throughput).

**Trade-off:** search no longer returns all 10k Smith matches or notes — appropriate for a lookup UI; full data stays on `/export`.

Evidence: `evidence/OPS-2201-explain-after.txt`, `evidence/OPS-2201-k6-after.txt`, `evidence/grafana-OPS-2201-search-load.png`

---

## OPS-2202 — App freezes, DB idle

`k6 run load-tests/reproduce-OPS-2202.js`

### Hypothesis
App connection-pool queueing — requests wait for a pool slot while MySQL looks idle.

### Observation
- `connectionLimit: 2`, isolated `/recent` ≈ **4 ms**
- 2000 VUs: p95 **1.74 s**, RPS **1141**, errors **0%** (before any fix)
- `Threads_connected = 51`, `Threads_running ≈ 2`, `max_connections = 151` → DB not refusing, just not executing much work

Evidence: `evidence/OPS-2202-k6-before.txt`, `evidence/OPS-2202-mysql-threads.txt`

### Root cause & capacity math

**Mechanism:** finite resource is **app pool slots**, not MySQL CPU.

```
Measured service time W ≈ 0.004 s per trivial query (isolated)
Surge target λ ≈ 2000 req/s (k6 ramp)
Required pool slots N ≈ λ × W = 2000 × 0.004 = 8 connections minimum
Chose 50 for headroom (≈ 6× measured need)
```

After pool=50, RPS plateaued ~**1200** with `Threads_running` still ~2 → next bottleneck is Node/JSON serialization, not the DB. Making the pool arbitrarily large would not help past that ceiling.

### Fix & verify

**Fix 1 (shipped):** `connectionLimit` / `maxIdle` **2 → 50** in `api/database.js`.  
After: p95 **624 ms**, median **348 ms**, RPS **1199**, errors **0.61%**.

**Fix 2 (shipped per review):** bounded in-flight gate — `MAX_INFLIGHT=250` middleware returns **503** when too many requests are active, instead of letting them queue forever (`load_shed_total` metric).

| Metric | Pool=50 only | Pool=50 + load shedding (2000 VU surge) |
|--------|--------------|----------------------------------------|
| p95 (successful) | 624 ms | **264 ms** |
| Error shape | 0.61% slow failures | **73.5% fast 503s** (intentional backpressure) |
| `load_shed_total` | — | 65,605 on `/api/patients/recent` |

Excess surge now fails fast with `Retry-After: 1` instead of timing out in the queue.

Evidence: `evidence/OPS-2202-k6-after.txt`, `evidence/OPS-2202-k6-after-loadshed.txt`, `evidence/grafana-OPS-2202-surge.png`

---

## OPS-2203 — Admissions fail under load

`k6 run load-tests/reproduce-OPS-2203.js`

### Hypothesis
Hot-row lock on one hospital; throughput capped at **1/W** when critical section holds for W seconds.

### Observation
- **429 × `ER_LOCK_WAIT_TIMEOUT`**
- Code path: `BEGIN` → `UPDATE beds` → **`await notifyBedRegistry()` (500 ms sleep)** → `COMMIT`
- Successful admits ≈ **2/s** with 500 VUs

Evidence: `evidence/OPS-2203-k6-before.txt`, `evidence/OPS-2203-db-errors.txt`, `evidence/OPS-2203-locks-during.txt`

### Root cause & capacity math

**Mechanism:** InnoDB exclusive row lock held for the entire open transaction.

```
Critical section includes 500 ms external notify inside the txn
W = 0.5 s per admit on the hot hospital row
Theoretical max throughput for that one row = 1 / W = 1 / 0.5 = 2 admits/s
500 VUs cannot beat this — they only lengthen the waiter queue
Waiters hit innodb_lock_wait_timeout = 5 s → ER_LOCK_WAIT_TIMEOUT
```

Extra concurrency on *different* hospitals is less coupled because locks are on different rows.

### Fix & verify
Atomic `UPDATE ... WHERE available_beds > 0`, **commit + release connection**, then notify **outside** the transaction.

**After:** errors **0%**, RPS **218**, p95 **2.37 s** (≥500 ms remains from notify itself, but no lock timeouts).

Evidence: `evidence/OPS-2203-k6-after.txt`, `evidence/grafana-OPS-2203-admit-load.png`

---

## OPS-2204 — Export crashes the service

`k6 run load-tests/reproduce-OPS-2204.js`

### Hypothesis
Unbounded `SELECT *` in heap → exceeds 160 MB cgroup → OOM restart loop.

### Observation
| Metric | Value |
|--------|-------|
| Lean export payload | ~15 MB for 100k rows |
| RestartCount | **10**, OOM=true |
| k6 errors | **100%** |

Evidence: `evidence/OPS-2204-docker-stats-during.txt`, `evidence/OPS-2204-k6-before.txt`

### Root cause & capacity math

**Mechanism:** O(N) memory per request when buffering the full result set.

```
Per-row lean JSON ≈ 150 B
Full export ≈ 100,000 × 150 B ≈ 15 MB per caller
With C = 50 concurrent exporters:
  resident memory ≈ C × 15 MB ≈ 750 MB (plus object overhead)
  container limit = 160 MB → kernel OOM kill → restart loop
```

Streaming with `highWaterMark: 100` bounds live rows in memory to O(batch) instead of O(N).

### Fix & verify

**Fix 1 (shipped):** stream rows to response with backpressure (`drain` / `pause`).  
After: RestartCount **0**, peak RSS **~121/160 MB**, heap **~33 MB**.

**Fix 2 (shipped per review):** `MAX_CONCURRENT_EXPORTS=3` — return **503 EXPORT_BUSY** when too many exports run at once.

| Metric | Streaming only | Streaming + export cap (50 VUs) |
|--------|----------------|----------------------------------|
| Restarts / OOM | 0 / false | **0 / false** |
| Peak RSS | ~121/160 MB | **83/160 MB** |
| Error shape | 10.5% **timeouts** (120 s) | **98.3% fast 503s**, successful exports p95 **2.18 s** |
| `load_shed_total{reason=export_cap}` | — | 1,135 |

Callers beyond the cap get an immediate 503 (~450 ms median) instead of waiting two minutes and timing out.

Evidence: `evidence/OPS-2204-k6-after.txt`, `evidence/OPS-2204-k6-after-export-cap.txt`, `evidence/grafana-OPS-2204-export-latency.png`

---

## Post-incident synthesis

### Cross-cutting theme
All four incidents were **finite-resource problems in different layers**:
- 2201: wrong access path + fat payloads (DB scan + app transfer time)
- 2202: too few pool slots (app tier, DB idle)
- 2203: lock held too long (DB serialization on one row)
- 2204: unbounded heap (app memory)

The fix always had to match **where the time or memory actually lives** — not where the ticket assumed.

### Blast radius (measured, worst first)
1. **OPS-2204** — whole process dies (100% fail, RestartCount=10); collateral damage to all routes on that instance
2. **OPS-2202** — every DB-backed route stalls in a surge (p95 1.74 s on cheapest query)
3. **OPS-2203** — 78% admit failures on hot hospital path
4. **OPS-2201** — search path slow; bystander `/recent` stays in SLO after fix (measured probe); before fix, DB stayed idle (`Threads_running ≈ 2`) so blast radius was app/search-specific, not a global DB outage

### One fix before launch
**OPS-2204 streaming export** — the only failure mode that hard-kills the process. Pool sizing and search fixes improve latency; export OOM takes the instance down.

### Alerts I'd ship
- 2201: p95(`/api/patients/search`) > 300 ms + rows_examined spike
- 2202: p95 on cheap routes up while `Threads_running` low; `load_shed_total` rate > 0
- 2203: `db_errors_total{code="ER_LOCK_WAIT_TIMEOUT"}` + `innodb_lock_waits`
- 2204: container RSS > 80% limit; restart rate; `load_shed_total{reason="export_cap"}`
