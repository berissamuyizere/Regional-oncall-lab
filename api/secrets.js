'use strict';

const { SecretsManagerClient, GetSecretValueCommand } = require('@aws-sdk/client-secrets-manager');

let cachedCreds;
let secretSource = { arn: 'env', versionId: 'n/a' };

function buildClient() {
  const config = { region: process.env.AWS_DEFAULT_REGION || 'us-east-1' };
  if (process.env.AWS_ENDPOINT_URL) {
    config.endpoint = process.env.AWS_ENDPOINT_URL;
  }
  return new SecretsManagerClient(config);
}

async function loadDbCredentials() {
  if (cachedCreds) {
    return cachedCreds;
  }

  const arn = process.env.DB_SECRET_ARN;
  if (!arn) {
    cachedCreds = {
      engine: 'mysql',
      username: process.env.MYSQL_USER || 'root',
      password: process.env.MYSQL_PASSWORD || 'labpassword',
      host: process.env.MYSQL_HOST || process.env.DB_HOST || 'mysql-db',
      port: Number(process.env.MYSQL_PORT || process.env.DB_PORT || 3306),
      dbname: process.env.MYSQL_DATABASE || 'capacity_lab',
    };
    secretSource = { arn: 'env', versionId: 'n/a' };
    return cachedCreds;
  }

  const client = buildClient();
  const response = await client.send(new GetSecretValueCommand({ SecretId: arn }));
  const parsed = JSON.parse(response.SecretString);

  cachedCreds = {
    engine: parsed.engine,
    username: parsed.username,
    password: parsed.password,
    host: process.env.DB_HOST || parsed.host,
    port: Number(process.env.DB_PORT || parsed.port),
    dbname: parsed.dbname,
  };

  secretSource = {
    arn: response.ARN || arn,
    versionId: response.VersionId || 'unknown',
  };

  // eslint-disable-next-line no-console
  console.log(`DB credentials loaded from Secrets Manager arn=${secretSource.arn} version=${secretSource.versionId}`);

  return cachedCreds;
}

function getSecretSource() {
  return { ...secretSource };
}

function clearCachedCredentials() {
  cachedCreds = undefined;
  secretSource = { arn: 'env', versionId: 'n/a' };
}

module.exports = {
  loadDbCredentials,
  getSecretSource,
  clearCachedCredentials,
};
