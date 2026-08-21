'use strict';

const fs = require('fs');
const mysql = require('mysql2/promise');
const { MongoClient } = require('mongodb');
const { loadDbCredentials } = require('./secrets');

const MONGO_URI = process.env.MONGO_URI || 'mongodb://mongo-db:27017';
const MONGO_DB_NAME = process.env.MONGO_DB || 'capacity_lab';

let pool;
let mongoClient;
let mongoDb;
let bootReady = false;
let bootError = null;
let mysqlConfig = {};

function resolveSslOptions(creds) {
  // Prefer VERIFY_CA when a CA is provided.
  if (process.env.AIVEN_CA_PEM) {
    return { ca: process.env.AIVEN_CA_PEM, rejectUnauthorized: true };
  }
  const caPath = process.env.MYSQL_SSL_CA || process.env.AIVEN_CA_FILE || process.env.AIVEN_CA_PATH;
  if (caPath && fs.existsSync(caPath)) {
    return { ca: fs.readFileSync(caPath), rejectUnauthorized: true };
  }
  // Aiven requires TLS. Group platform uses REQUIRED (rejectUnauthorized:false)
  // when no CA file is mounted — enough for C3/C8 on LocalStack + Aiven.
  const host = (creds && creds.host) || '';
  if (process.env.DB_SECRET_ARN || host.includes('aivencloud.com')) {
    return { rejectUnauthorized: false };
  }
  return undefined;
}

async function initDatabase() {
  if (bootReady) {
    return;
  }

  try {
    const creds = await loadDbCredentials();
    mysqlConfig = {
      host: creds.host,
      port: creds.port,
      user: creds.username,
      password: creds.password,
      database: creds.dbname,
      waitForConnections: true,
      connectionLimit: Number(process.env.MYSQL_POOL_SIZE || 50),
      queueLimit: 0,
      connectTimeout: 10_000,
      maxIdle: Number(process.env.MYSQL_POOL_SIZE || 50),
      idleTimeout: 60_000,
      enableKeepAlive: true,
    };

    const ssl = resolveSslOptions(creds);
    if (ssl) {
      mysqlConfig.ssl = ssl;
    }

    pool = mysql.createPool(mysqlConfig);
    const conn = await pool.getConnection();
    await conn.ping();
    conn.release();
    bootReady = true;
    bootError = null;
  } catch (err) {
    bootReady = false;
    bootError = err.message;
    throw err;
  }
}

function getPool() {
  if (!pool) {
    throw new Error('Database pool is not initialized');
  }
  return pool;
}

async function pingDatabase() {
  if (!pool) {
    return false;
  }
  try {
    const conn = await pool.getConnection();
    await conn.ping();
    conn.release();
    return true;
  } catch (_) {
    return false;
  }
}

function getReadinessState({ inflight = 0, maxInflight = 250 } = {}) {
  const reasons = [];

  if (bootError) {
    reasons.push(`boot_error:${bootError}`);
  }
  if (!bootReady) {
    reasons.push('database_not_initialized');
  }
  if (inflight >= maxInflight) {
    reasons.push('inflight_cap_reached');
  }

  return {
    ready: reasons.length === 0,
    reasons,
  };
}

async function getMongo() {
  if (!mongoDb) {
    mongoClient = new MongoClient(MONGO_URI, {
      maxPoolSize: 5,
      serverSelectionTimeoutMS: 5_000,
    });
    await mongoClient.connect();
    mongoDb = mongoClient.db(MONGO_DB_NAME);
  }
  return mongoDb;
}

async function closeAll() {
  bootReady = false;
  if (pool) {
    try { await pool.end(); } catch (_) { /* ignore */ }
    pool = undefined;
  }
  if (mongoClient) {
    try { await mongoClient.close(); } catch (_) { /* ignore */ }
    mongoClient = undefined;
    mongoDb = undefined;
  }
}

module.exports = {
  MYSQL_CONFIG: mysqlConfig,
  MONGO_URI,
  MONGO_DB_NAME,
  initDatabase,
  getPool,
  pingDatabase,
  getReadinessState,
  getMongo,
  closeAll,
};
