import assert from 'node:assert/strict';
import { afterEach, beforeEach, test } from 'node:test';

import { getPublicSummary, recordSnapshot } from '../src/support/ledger.js';
import { ensureSupportSchema } from '../src/support/schema.js';
import { createTestDb } from './test-db.js';

let testDb;
let db;

beforeEach(async () => {
  testDb = await createTestDb();
  db = testDb.db;
});
afterEach(() => testDb.close());

const at = (day) => new Date(`${day}T00:00:00Z`);

function snap(overrides = {}) {
  return {
    platform: 'ios',
    environment: 'production',
    transactionKey: 't1',
    productId: 'kcc.support.learning',
    purchasedAt: at('2027-01-10'),
    currency: 'KRW',
    paidKrw: 5000,
    refundedKrw: 0,
    fullyRefunded: false,
    reviewReason: null,
    observedAt: at('2027-01-10'),
    eventKey: 'e1',
    eventType: 'ONE_TIME_CHARGE',
    ...overrides,
  };
}

async function totals(year) {
  const { rows } = await db.query(
    `SELECT coalesce(sum(paid_krw - refunded_krw), 0)::text AS net,
            coalesce(sum(support_count), 0)::int AS count,
            coalesce(sum(review_count), 0)::int AS review
     FROM support_year_totals WHERE year = $1`,
    [year],
  );
  return rows[0];
}

async function setVisible(value) {
  await db.query(
    `INSERT INTO app_metadata (key, value_json) VALUES ('support', $1::jsonb)
     ON CONFLICT (key) DO UPDATE SET value_json = EXCLUDED.value_json`,
    [JSON.stringify({ countVisible: value })],
  );
}

const summary = (now = at('2027-01-15')) =>
  getPublicSummary(db, { now, aggregationStart: new Date('2027-01-01T00:00:00+09:00') });

test('같은 거래를 10번 동시에 저장해도 한 번만 합산', async () => {
  await Promise.all(Array.from({ length: 10 }, () => recordSnapshot(db, snap())));
  assert.deepEqual(await totals(2027), { net: '5000', count: 1, review: 0 });
});

test('환불이 먼저 오고 구매가 늦게 와도 환불 상태 유지', async () => {
  await recordSnapshot(db, snap({
    refundedKrw: 5000, fullyRefunded: true, observedAt: at('2027-01-12'), eventKey: 'e2',
  }));
  assert.equal(await recordSnapshot(db, snap()), 'stale');
  assert.deepEqual(await totals(2027), { net: '0', count: 0, review: 0 });
});

test('환불 취소는 금액과 횟수를 되돌림', async () => {
  await recordSnapshot(db, snap());
  await recordSnapshot(db, snap({
    refundedKrw: 5000, fullyRefunded: true, observedAt: at('2027-01-12'), eventKey: 'e2',
  }));
  assert.equal(
    await recordSnapshot(db, snap({ observedAt: at('2027-01-13'), eventKey: 'e3' })),
    'saved',
  );
  assert.deepEqual(await totals(2027), { net: '5000', count: 1, review: 0 });
});

test('한국 시간으로 연도 구분', async () => {
  await recordSnapshot(db, snap({
    transactionKey: 'a', eventKey: 'a', purchasedAt: new Date('2026-12-31T14:59:59Z'),
  }));
  await recordSnapshot(db, snap({
    transactionKey: 'b', eventKey: 'b', purchasedAt: new Date('2026-12-31T15:00:00Z'),
  }));
  assert.equal((await totals(2026)).net, '5000');
  assert.equal((await totals(2027)).net, '5000');
});

test('sandbox는 금액과 횟수에서 모두 제외', async () => {
  await recordSnapshot(db, snap({ environment: 'sandbox' }));
  assert.deepEqual(await totals(2027), { net: '0', count: 0, review: 0 });
});

test('외화는 금액에서 빠지고 횟수와 확인 필요 건수에는 포함', async () => {
  await recordSnapshot(db, snap({ currency: 'USD', paidKrw: 0, reviewReason: 'currency' }));
  assert.deepEqual(await totals(2027), { net: '0', count: 1, review: 1 });
});

test('외화 전액 환불은 횟수에서도 제외', async () => {
  await recordSnapshot(db, snap({
    currency: 'USD', paidKrw: 0, reviewReason: 'currency', fullyRefunded: true,
  }));
  assert.equal((await totals(2027)).count, 0);
});

test('할인 코드 결제는 횟수에서 제외', async () => {
  await recordSnapshot(db, snap({ paidKrw: 0, reviewReason: 'offer' }));
  assert.deepEqual(await totals(2027), { net: '0', count: 0, review: 1 });
});

test('부분 환불은 횟수에 남음', async () => {
  await recordSnapshot(db, snap({ refundedKrw: 2000 }));
  assert.deepEqual(await totals(2027), { net: '3000', count: 1, review: 0 });
});

test('공개 설정이 없거나 꺼져 있으면 count가 null', async () => {
  await recordSnapshot(db, snap());
  assert.equal((await summary()).count, null);
  await setVisible(false);
  assert.equal((await summary()).count, null);
});

test('공개 응답은 횟수만 담고 금액이 없음', async () => {
  await recordSnapshot(db, snap());
  await setVisible(true);
  assert.deepEqual(await summary(), {
    year: 2027,
    count: 1,
    aggregationStartedAt: '2026-12-31T15:00:00.000Z',
    asOf: '2027-01-15T00:00:00.000Z',
  });
});

test('다음 해에는 한국 시간 새해부터 0번으로 시작', async () => {
  await recordSnapshot(db, snap());
  await setVisible(true);
  const result = await summary(new Date('2027-12-31T15:00:00Z'));
  assert.equal(result.year, 2028);
  assert.equal(result.count, 0);
  assert.equal(result.aggregationStartedAt, '2027-12-31T15:00:00.000Z');
});

test('스키마를 두 번 만들어도 기록 유지', async () => {
  await recordSnapshot(db, snap());
  await ensureSupportSchema(db);
  assert.equal((await totals(2027)).net, '5000');
});

test('저장 도중 연결이 끊겨도 프로세스가 유지되고 다음 저장 성공', async () => {
  const poolErrors = [];
  db.on('error', (error) => poolErrors.push(error));
  const breaking = {
    async connect() {
      const client = await db.connect();
      const query = client.query.bind(client);
      client.query = async (text, values) => {
        if (String(text).includes('INSERT INTO support_transactions')) {
          client.query = query;
          await db.query('SELECT pg_terminate_backend($1)', [client.processID]);
          await new Promise((resolve) => setTimeout(resolve, 50));
        }
        return query(text, values);
      };
      return client;
    },
  };
  await assert.rejects(recordSnapshot(breaking, snap()));
  assert.equal(await recordSnapshot(db, snap()), 'saved');
});
