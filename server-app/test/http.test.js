import assert from 'node:assert/strict';
import http from 'node:http';
import { afterEach, beforeEach, test } from 'node:test';

import {
  VerificationException,
  VerificationStatus,
} from '@apple/app-store-server-library';

import { createSupportHandler } from '../src/support/http.js';
import { createSupport } from '../src/support/index.js';
import { createTestDb } from './test-db.js';

const aggregationStart = new Date('2027-01-01T00:00:00+09:00');
const applePath = '/kcc/v1/support/notifications/apple';
const snapshot = {
  platform: 'ios',
  environment: 'production',
  transactionKey: 't1',
  productId: 'kcc.support.learning',
  purchasedAt: new Date('2027-01-10T00:00:00Z'),
  currency: 'KRW',
  paidKrw: 5500,
  refundedKrw: 0,
  fullyRefunded: false,
  reviewReason: null,
  observedAt: new Date('2027-01-10T00:00:00Z'),
  eventKey: 'e1',
  eventType: 'ONE_TIME_CHARGE',
};

let testDb;
let server;
beforeEach(async () => { testDb = await createTestDb(); });
afterEach(async () => {
  await new Promise((resolve) => (server ? server.close(resolve) : resolve()));
  server = null;
  await testDb.close();
});

async function call(options, path, init) {
  const handler = createSupportHandler({ aggregationStart, log: () => {}, ...options });
  server = http.createServer(async (req, res) => {
    if (!(await handler(req, res, new URL(req.url, 'http://x')))) {
      res.writeHead(404).end();
    }
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  return fetch(`http://127.0.0.1:${server.address().port}${path}`, init);
}
const post = (body) => ({ method: 'POST', body: typeof body === 'string' ? body : JSON.stringify(body) });
const accepts = (result) => ({ decode: async () => result });
const rejects = (status) => ({
  decode: async () => { throw new VerificationException(VerificationStatus[status]); },
});
const signed = { signedPayload: 'signed' };

test('횟수 조회 200', async () => {
  const res = await call({ db: testDb.db }, '/kcc/v1/support/summary');
  assert.equal(res.status, 200);
  assert.deepEqual(Object.keys(await res.json()).sort(), ['aggregationStartedAt', 'asOf', 'count', 'year']);
});

test('DB가 없으면 횟수 조회 503', async () => {
  assert.equal((await call({ db: null }, '/kcc/v1/support/summary')).status, 503);
});

test('후원 경로가 아니면 처리하지 않음', async () => {
  assert.equal((await call({ db: testDb.db }, '/kcc/v1/saints')).status, 404);
});

test('허용하지 않는 메서드 405', async () => {
  assert.equal((await call({ db: testDb.db }, applePath)).status, 405);
});

test('Apple 알림을 저장하면 200', async () => {
  const res = await call({ db: testDb.db, appleVerifier: accepts(snapshot) }, applePath, post(signed));
  assert.equal(res.status, 200);
  const { rows } = await testDb.db.query('SELECT paid_krw FROM support_transactions');
  assert.deepEqual(rows, [{ paid_krw: '5500' }]);
});

test('무시할 알림도 200', async () => {
  const res = await call({ db: testDb.db, appleVerifier: accepts(null) }, applePath, post(signed));
  assert.equal(res.status, 200);
});

test('서명 오류 400', async () => {
  const res = await call(
    { db: testDb.db, appleVerifier: rejects('VERIFICATION_FAILURE') }, applePath, post(signed));
  assert.equal(res.status, 400);
});

test('서명 확인 중 일시 오류는 500', async () => {
  const res = await call(
    { db: testDb.db, appleVerifier: rejects('RETRYABLE_VERIFICATION_FAILURE') }, applePath, post(signed));
  assert.equal(res.status, 500);
});

test('JSON이 아니거나 signedPayload가 없으면 400', async () => {
  const res = await call({ db: testDb.db, appleVerifier: accepts(snapshot) }, applePath, post('null'));
  assert.equal(res.status, 400);
});

test('256KB 초과 413', async () => {
  const res = await call(
    { db: testDb.db, appleVerifier: accepts(snapshot) }, applePath, post('x'.repeat(256 * 1024 + 1)));
  assert.equal(res.status, 413);
});

test('저장 실패 500', async () => {
  const db = { connect: async () => { throw new Error('db down'); } };
  const res = await call({ db, appleVerifier: accepts(snapshot) }, applePath, post(signed));
  assert.equal(res.status, 500);
});

test('Apple 설정이 없으면 503', async () => {
  assert.equal((await call({ db: testDb.db }, applePath, post(signed))).status, 503);
});

test('스토어 설정이 비어 있거나 잘못돼도 경고만 남기고 시작', async () => {
  for (const env of [
    {},
    { APPLE_APP_ID: '', GOOGLE_PUBSUB_SUBSCRIPTION: '', SUPPORT_AGGREGATION_START: '' },
    {
      APPLE_APP_ID: 'abc',
      GOOGLE_PUBSUB_SUBSCRIPTION: 'projects/p/subscriptions/s',
      GOOGLE_APPLICATION_CREDENTIALS: '/없는/파일.json',
      SUPPORT_AGGREGATION_START: 'abc',
    },
  ]) {
    const warnings = [];
    const support = createSupport({ db: testDb.db, env, log: (m) => warnings.push(m) });
    support.start();
    await support.stop();
    assert.ok(warnings.some((m) => m.includes('Apple')));
    assert.ok(warnings.some((m) => m.includes('Google')));
  }
});

test('후원 표를 만들지 못해도 예외 없이 경고만 남김', async () => {
  const warnings = [];
  const db = { query: async () => { throw new Error('view'); } };
  const support = createSupport({ db, env: {}, log: (m) => warnings.push(m) });
  await support.prepareStorage();
  assert.ok(warnings.some((m) => m.includes('storage')));
});
