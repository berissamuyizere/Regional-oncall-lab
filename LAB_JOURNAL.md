# Lab Journal — Regional Health


Group breakdown: [PHASE1_GROUP_BREAKDOWN.md](./PHASE1_GROUP_BREAKDOWN.md)  
Evidence: [evidence/](./evidence/) · Scars: [SCARS.md](./SCARS.md)

---

## Baseline

`k6 run load-tests/00-baseline.js`

| Metric | Value |
|--------|-------|
| RPS | 49.64 |
| p50 / p95 / p99 | 1.71 ms / 4.46 ms / ~130 ms |
| Error rate | 0% |
| Heap used | ~20.4 MB |

100k patients seeded. No index on `last_name` at start.  
See `evidence/00-baseline-k6.txt`.

---

## OPS-2201 — Patient search

`k6 run load-tests/reproduce-OPS-2201.js`

### Hypothesis
I thought search was doing a full table scan on `last_name` (no index). Planned to check with `EXPLAIN ANALYZE`.

### Observation
EXPLAIN showed `access_type=ALL`, ~98k rows examined, 10k Smith matches. One request alone was fine (~69 ms) but returned ~3.5 MB because of `SELECT *` + notes.

Under 200 VUs: p95 = 17.83 s, RPS = 17.3, 0% errors.

I added the index first. EXPLAIN switched to an index lookup, but under load p95 was still ~16.7 s. So the missing index was real, but not the whole story — each response was huge and the pool only had 2 connections.

| Metric | Under load |
|--------|------------|
| p95 | 17.83 s (baseline recent was 4.46 ms) |
| RPS | 17.3 |
| Rows examined | ~98k |

`evidence/OPS-2201-explain-before.txt`, `evidence/OPS-2201-k6-before.txt`

### Root cause
No index on `last_name` → full scan. Also returning all matching rows with notes (~3.5 MB). With pool size 2 and 200 VUs: roughly L=200, λ≈17 → wait ~12 s.

### Fix & verify
Added `idx_patients_last_name`, stopped selecting notes, `LIMIT 100`.

After: p95 = 211 ms, RPS = 1069, response ~15 KB.

`evidence/OPS-2201-explain-after.txt`, `evidence/OPS-2201-k6-after.txt`

---

## OPS-2202 — App freezes, DB idle

`k6 run load-tests/reproduce-OPS-2202.js`

### Hypothesis
Connection pool too small — requests wait in the app while MySQL looks idle. Check pool config vs `Threads_running`.

### Observation
`connectionLimit` was 2. Recent alone ~4 ms. At 2000 VUs: p95 = 1.74 s, RPS = 1141, 0% errors.

During load: `Threads_connected` high, `Threads_running` ≈ 2. `max_connections` = 151 so MySQL wasn’t refusing connections.

| Metric | Value |
|--------|-------|
| p95 | 1.74 s |
| RPS | 1141 |
| Errors | 0% |

`evidence/OPS-2202-k6-before.txt`, `evidence/OPS-2202-mysql-threads.txt`

### Root cause
App pool of 2. Time is spent waiting for a free connection, not in MySQL.

Needed size ≈ λ × W = 2000 × 0.004 ≈ 8. I set 50. Past that, RPS stuck around ~1.2k — probably Node/JSON next.

### Fix & verify
`connectionLimit` / `maxIdle`: 2 → 50.

After: p95 = 624 ms, median = 348 ms, RPS = 1199, errors = 0.61%.

Would also want load shedding at the edge so a burst returns 503 instead of hanging everyone.

`evidence/OPS-2202-k6-after.txt`

---

## OPS-2203 — Admissions fail under load

`k6 run load-tests/reproduce-OPS-2203.js`

### Hypothesis
Everyone hitting the same hospital row — lock waits. Check `data_locks` / `innodb_lock_waits`. Throughput should sit near 1/W if the lock is held for W seconds.

### Observation
429 × `ER_LOCK_WAIT_TIMEOUT`. Code did UPDATE, then slept 500 ms inside the transaction for `notifyBedRegistry`, then COMMIT.

Successful admits ≈ 2/s with 500 VUs → matches 1/0.5.

| Metric | Value |
|--------|-------|
| p95 | 51.3 s |
| Successful admits/s | ~2 |
| Error rate | 78.4% |

`evidence/OPS-2203-k6-before.txt`, `evidence/OPS-2203-db-errors.txt`, `evidence/OPS-2203-locks-during.txt`

### Root cause
Row lock held for the whole 500 ms notify. Extra concurrency just fills the wait queue until timeout (5 s).

### Fix & verify
`UPDATE ... WHERE available_beds > 0`, commit and release, then notify after.

After: 0% errors, RPS = 218, p95 = 2.37 s, successes 118 → 7030.

`evidence/OPS-2203-k6-after.txt`

---

## OPS-2204 — Export crashes the service

`k6 run load-tests/reproduce-OPS-2204.js`

### Hypothesis
Export loads all patients into memory at once and blows the 160 MB limit. Watch heap, `docker stats`, restarts.

### Observation

| Metric | Value |
|--------|-------|
| Payload | ~15 MB JSON for 100k rows |
| RestartCount | 10, OOM=true |
| k6 errors | 100% |

50 concurrent exports × that payload ≫ 160 MB.

`evidence/OPS-2204-docker-stats-during.txt`, `evidence/OPS-2204-k6-before.txt`

### Root cause
`SELECT *` buffered in the app — memory grows with table size. Hits cgroup limit → OOM → restart loop, everyone on that instance fails.

### Fix & verify
Stream the query (`highWaterMark: 100`), skip notes, write the response as rows arrive.

After: 0 restarts, peak mem ~121/160 MB, heap ~33 MB, errors 10.5% (timeouts under heavy concurrent export, not crashes).

`evidence/OPS-2204-docker-stats-after-during.txt`, `evidence/OPS-2204-k6-after.txt`

---

## Synthesis

Worst blast radius first:
1. OPS-2204 — whole process dies (100% fail, 10 restarts)
2. OPS-2202 — every DB call stalls in a surge
3. OPS-2203 — most admits to one hospital fail
4. OPS-2201 — only search is bad

If I could ship one fix before launch: the export streaming fix. That one took down the whole service.

Alerts I’d want:
- 2201: search p95 high + rows examined high
- 2202: cheap endpoints slow while `Threads_running` stays low
- 2203: `ER_LOCK_WAIT_TIMEOUT` rate
- 2204: memory near limit / container restarts during export
