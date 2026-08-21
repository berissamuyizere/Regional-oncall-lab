'use strict';

/**
 * server.js
 * -----------------------------------------------------------------------------
 * Express API for the Regional Health admissions & patient-lookup service.
 *
 * Endpoints:
 *   GET  /api/patients/recent        Recent patients widget
 *   GET  /api/patients/search        Patient lookup by last name
 *   POST /api/hospitals/:id/admit    Admit a patient (decrement bed count)
 *   GET  /api/patients/export        Full patient export for the analytics team
 *   GET  /api/audit/ping             Mongo audit-store health probe
 *   GET  /metrics                    Prometheus metrics
 */

const express = require('express');
const client = require('prom-client');
const { getSecretSource } = require('./secrets');
const {
  initDatabase,
  getPool,
  getMongo,
  pingDatabase,
  getReadinessState,
} = require('./database');

const app = express();
app.use(express.json());

const PORT = Number(process.env.PORT || 3000);

// ---------------------------------------------------------------------------
// Prometheus metrics
// ---------------------------------------------------------------------------
const register = new client.Registry();
register.setDefaultLabels({ app: 'capacity-api' });

// Default process/GC/heap metrics.
client.collectDefaultMetrics({ register, gcDurationBuckets: [0.001, 0.01, 0.1, 1, 2, 5] });

const httpRequestDuration = new client.Histogram({
  name: 'http_request_duration_seconds',
  help: 'Duration of HTTP requests in seconds',
  labelNames: ['method', 'route', 'status_code'],
  buckets: [0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10],
  registers: [register],
});

const httpRequestsTotal = new client.Counter({
  name: 'http_requests_total',
  help: 'Total number of HTTP requests',
  labelNames: ['method', 'route', 'status_code'],
  registers: [register],
});

const dbErrorsTotal = new client.Counter({
  name: 'db_errors_total',
  help: 'Total number of database errors by type',
  labelNames: ['route', 'code'],
  registers: [register],
});

const loadShedTotal = new client.Counter({
  name: 'load_shed_total',
  help: 'Requests rejected because the service is at capacity',
  labelNames: ['route', 'reason'],
  registers: [register],
});

// ---------------------------------------------------------------------------
// Bounded in-flight gate (OPS-2202) — fail fast with 503 instead of queuing
// unbounded work when a surge exceeds what the app can serve.
// ---------------------------------------------------------------------------
const MAX_INFLIGHT = Number(process.env.MAX_INFLIGHT || 250);
let inflight = 0;

function trackInflight(req, res, next) {
  const probePaths = ['/health', '/healthz', '/readyz', '/metrics', '/debug/secret-source'];
  if (probePaths.includes(req.path)) {
    return next();
  }

  if (inflight >= MAX_INFLIGHT) {
    const route = req.path.startsWith('/api/') ? req.path.split('/').slice(0, 4).join('/') : req.path;
    loadShedTotal.inc({ route, reason: 'inflight_cap' });
    res.set('Retry-After', '1');
    return res.status(503).json({
      error: 'OVERLOADED',
      message: 'Service temporarily overloaded; try again shortly',
    });
  }

  inflight += 1;
  let released = false;
  const release = () => {
    if (!released) {
      released = true;
      inflight -= 1;
    }
  };
  res.on('finish', release);
  res.on('close', release);
  next();
}

// ---------------------------------------------------------------------------
// Export concurrency cap (OPS-2204) — streaming bounds memory per request,
// but many concurrent streams still saturate bandwidth and CPU.
// ---------------------------------------------------------------------------
const MAX_CONCURRENT_EXPORTS = Number(process.env.MAX_CONCURRENT_EXPORTS || 3);
let activeExports = 0;

// Per-request timing + counting middleware
app.use(trackInflight);
app.use((req, res, next) => {
  const end = httpRequestDuration.startTimer();
  res.on('finish', () => {
    const route = req.route ? req.baseUrl + req.route.path : req.path;
    const labels = { method: req.method, route, status_code: res.statusCode };
    end(labels);
    httpRequestsTotal.inc(labels);
  });
  next();
});

// ---------------------------------------------------------------------------
// Health & metrics (C4)
// ---------------------------------------------------------------------------
app.get('/health', (_req, res) => res.json({ status: 'ok' }));

app.get('/healthz', (_req, res) => {
  res.status(200).json({ status: 'alive' });
});

app.get('/readyz', async (_req, res) => {
  const dbUp = await pingDatabase();
  const state = getReadinessState({ inflight, maxInflight: MAX_INFLIGHT });
  const reasons = [...state.reasons];
  if (!dbUp) {
    reasons.push('database_unreachable');
  }
  if (reasons.length === 0) {
    return res.status(200).json({ status: 'ready' });
  }
  return res.status(503).json({ status: 'not_ready', reasons });
});

app.get('/debug/secret-source', (_req, res) => {
  res.json(getSecretSource());
});

app.get('/metrics', async (_req, res) => {
  res.set('Content-Type', register.contentType);
  res.end(await register.metrics());
});

// ---------------------------------------------------------------------------
// Recent patients widget
// ---------------------------------------------------------------------------
app.get('/api/patients/recent', async (_req, res) => {
  try {
    const pool = getPool();
    const [rows] = await pool.query(
      'SELECT * FROM patients ORDER BY id DESC LIMIT 50'
    );
    res.json({ count: rows.length, data: rows });
  } catch (err) {
    dbErrorsTotal.inc({ route: '/api/patients/recent', code: err.code || 'UNKNOWN' });
    res.status(500).json({ error: err.code || 'ERROR', message: err.message });
  }
});

// ---------------------------------------------------------------------------
// Patient lookup by last name
// ---------------------------------------------------------------------------
app.get('/api/patients/search', async (req, res) => {
  const lastName = req.query.lastName || '';
  try {
    const pool = getPool();
    const [rows] = await pool.query(
      `SELECT id, first_name, last_name, email, diagnosis, created_at
       FROM patients
       WHERE last_name = ?
       LIMIT 100`,
      [lastName]
    );
    res.json({ count: rows.length, lastName, data: rows });
  } catch (err) {
    dbErrorsTotal.inc({ route: '/api/patients/search', code: err.code || 'UNKNOWN' });
    res.status(500).json({ error: err.code || 'ERROR', message: err.message });
  }
});

// ---------------------------------------------------------------------------
// Admit a patient to a hospital (decrement available beds).
// ---------------------------------------------------------------------------
app.post('/api/hospitals/:id/admit', async (req, res) => {
  const hospitalId = Number(req.params.id);
  const pool = getPool();
  let conn;
  try {
    conn = await pool.getConnection();
    await conn.beginTransaction();

    const [result] = await conn.query(
      `UPDATE hospitals
       SET available_beds = available_beds - 1
       WHERE id = ? AND available_beds > 0`,
      [hospitalId]
    );

    if (result.affectedRows === 0) {
      await conn.rollback();
      return res.status(409).json({ error: 'NO_BEDS', message: 'No beds available' });
    }

    await conn.commit();
    conn.release();
    conn = null;

    await notifyBedRegistry(hospitalId);

    res.json({ status: 'admitted', hospitalId });
  } catch (err) {
    if (conn) {
      try { await conn.rollback(); } catch (_) { /* ignore */ }
    }
    dbErrorsTotal.inc({ route: '/api/hospitals/:id/admit', code: err.code || 'UNKNOWN' });
    res.status(500).json({ error: err.code || 'ERROR', message: err.message });
  } finally {
    if (conn) conn.release();
  }
});

// Stand-in for the external registry client used by the admit flow.
function notifyBedRegistry(_hospitalId) {
  return new Promise((r) => setTimeout(r, 500));
}

// ---------------------------------------------------------------------------
// Full patient export for the analytics/ETL team.
// ---------------------------------------------------------------------------
app.get('/api/patients/export', async (_req, res) => {
  if (activeExports >= MAX_CONCURRENT_EXPORTS) {
    loadShedTotal.inc({ route: '/api/patients/export', reason: 'export_cap' });
    res.set('Retry-After', '5');
    return res.status(503).json({
      error: 'EXPORT_BUSY',
      message: 'Too many concurrent exports; retry later',
    });
  }

  activeExports += 1;
  let exportReleased = false;
  const releaseExport = () => {
    if (!exportReleased) {
      exportReleased = true;
      activeExports -= 1;
    }
  };
  res.on('finish', releaseExport);
  res.on('close', releaseExport);

  let conn;
  try {
    const pool = getPool();
    conn = await pool.getConnection();

    res.setHeader('Content-Type', 'application/json; charset=utf-8');
    res.write('{"data":[');

    let first = true;
    let count = 0;
    let closed = false;

    const finishErr = (err) => {
      if (closed) return;
      closed = true;
      dbErrorsTotal.inc({ route: '/api/patients/export', code: err.code || 'UNKNOWN' });
      try { conn.release(); } catch (_) { /* ignore */ }
      conn = null;
      if (!res.headersSent) {
        res.status(500).json({ error: err.code || 'ERROR', message: err.message });
      } else {
        res.end();
      }
    };

    const queryStream = conn.connection
      .query(
        `SELECT id, first_name, last_name, email, diagnosis, created_at
         FROM patients
         ORDER BY id`
      )
      .stream({ highWaterMark: 100 });

    queryStream.on('data', (row) => {
      const json = JSON.stringify(row);
      const chunk = (first ? '' : ',') + json;
      first = false;
      count += 1;
      if (!res.write(chunk)) {
        queryStream.pause();
        res.once('drain', () => queryStream.resume());
      }
    });

    queryStream.on('error', finishErr);

    queryStream.on('end', () => {
      if (closed) return;
      closed = true;
      res.write(`],"count":${count}}`);
      res.end();
      try { conn.release(); } catch (_) { /* ignore */ }
      conn = null;
    });

    res.on('close', () => {
      if (!queryStream.destroyed) queryStream.destroy();
    });
  } catch (err) {
    if (conn) {
      try { conn.release(); } catch (_) { /* ignore */ }
    }
    dbErrorsTotal.inc({ route: '/api/patients/export', code: err.code || 'UNKNOWN' });
    if (!res.headersSent) {
      res.status(500).json({ error: err.code || 'ERROR', message: err.message });
    }
  }
});

// ---------------------------------------------------------------------------
// Mongo audit-store health probe
// ---------------------------------------------------------------------------
app.get('/api/audit/ping', async (_req, res) => {
  try {
    const db = await getMongo();
    const result = await db.command({ ping: 1 });
    res.json({ mongo: result });
  } catch (err) {
    res.status(500).json({ error: 'MONGO_ERROR', message: err.message });
  }
});

// ---------------------------------------------------------------------------
// Boot — resolve Secrets Manager creds before accepting traffic (C3)
// ---------------------------------------------------------------------------
async function start() {
  await initDatabase();
  app.listen(PORT, () => {
    // eslint-disable-next-line no-console
    console.log(`capacity-api listening on :${PORT} (healthz /readyz /metrics)`);
  });
}

start().catch((err) => {
  // eslint-disable-next-line no-console
  console.error('FATAL: failed to start capacity-api', err);
  process.exit(1);
});
