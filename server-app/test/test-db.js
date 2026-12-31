import { randomBytes } from 'node:crypto';
import pg from 'pg';

import { ensureSupportSchema } from '../src/support/schema.js';

export async function createTestDb() {
  const connectionString = process.env.TEST_DATABASE_URL;
  if (!connectionString) throw new Error('TEST_DATABASE_URL is required');

  const schema = `test_${randomBytes(6).toString('hex')}`;
  const admin = new pg.Client({ connectionString });
  await admin.connect();
  await admin.query(`CREATE SCHEMA ${schema}`);

  const db = new pg.Pool({
    connectionString,
    options: `-c search_path=${schema}`,
  });
  await db.query(`
    CREATE TABLE app_metadata (
      key text PRIMARY KEY,
      value_json jsonb NOT NULL DEFAULT '{}'::jsonb,
      updated_at timestamptz NOT NULL DEFAULT now()
    )
  `);
  await ensureSupportSchema(db);

  return {
    db,
    async close() {
      await db.end();
      await admin.query(`DROP SCHEMA ${schema} CASCADE`);
      await admin.end();
    },
  };
}
