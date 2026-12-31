import fs from 'node:fs';
import { parseArgs } from 'node:util';
import { AppStoreServerAPIClient, Environment } from '@apple/app-store-server-library';
import pg from 'pg';

import { backfillApple } from '../src/support/backfill.js';
import { appleVerifierFromEnv } from '../src/support/index.js';
import { recordSnapshot } from '../src/support/ledger.js';
import { packageName } from '../src/support/products.js';

const { values } = parseArgs({
  options: {
    from: { type: 'string' },
    environment: { type: 'string', default: 'production' },
    apply: { type: 'boolean', default: false },
  },
});
const environment = { production: Environment.PRODUCTION, sandbox: Environment.SANDBOX }[
  values.environment
];
const from = new Date(`${values.from}T00:00:00+09:00`);
if (!environment || Number.isNaN(from.getTime())) {
  console.error('사용법: support-backfill-apple.mjs --from 2027-01-01 [--environment sandbox] [--apply]');
  process.exit(1);
}

const { env } = process;
const verifier = appleVerifierFromEnv(env, console.error);
if (!verifier || !env.APPLE_API_KEY_ID || !env.APPLE_API_ISSUER_ID) {
  console.error('APPLE_APP_ID, APPLE_API_KEY_ID, APPLE_API_ISSUER_ID 설정이 필요합니다.');
  process.exit(1);
}

const client = new AppStoreServerAPIClient(
  fs.readFileSync(env.APPLE_API_KEY_FILE || '/run/secrets/apple-api-key.p8', 'utf8'),
  env.APPLE_API_KEY_ID,
  env.APPLE_API_ISSUER_ID,
  packageName,
  environment,
);
const db = new pg.Pool({
  host: env.POSTGRES_HOST || 'db',
  port: Number(env.POSTGRES_PORT || 5432),
  database: env.POSTGRES_DB,
  user: env.POSTGRES_USER,
  password: env.POSTGRES_PASSWORD,
});

try {
  const result = await backfillApple({
    client,
    decode: verifier.decode,
    record: (snapshot) => recordSnapshot(db, snapshot),
    from,
    to: new Date(),
    apply: values.apply,
  });
  console.log(values.apply ? '저장 완료' : '확인만 함(저장하지 않음)', result);
} finally {
  await db.end();
}
