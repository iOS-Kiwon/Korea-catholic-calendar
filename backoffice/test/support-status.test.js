import assert from 'node:assert/strict';
import { after, before, beforeEach, test } from 'node:test';

import { recordSnapshot } from '../../server-app/src/support/ledger.js';
import { createTestDb } from '../../server-app/test/test-db.js';
import {
  isSameOrigin,
  loadSupportStatus,
  saveCountVisible,
  supportStatusPage,
} from '../src/support-status.js';

let testDb;
let db;
before(async () => { testDb = await createTestDb(); db = testDb.db; });
after(() => testDb.close());
beforeEach(() => db.query('TRUNCATE support_transactions, support_transaction_events, app_metadata'));

let sequence = 0;
function add(overrides = {}) {
  sequence += 1;
  return recordSnapshot(db, {
    platform: 'ios',
    environment: 'production',
    transactionKey: `secret-key-${sequence}`,
    productId: 'kcc.support.learning',
    purchasedAt: new Date('2027-01-10T00:00:00Z'),
    currency: 'KRW',
    paidKrw: 5000,
    refundedKrw: 0,
    fullyRefunded: false,
    reviewReason: null,
    observedAt: new Date('2027-01-10T00:00:00Z'),
    eventKey: `e${sequence}`,
    eventType: 'X',
    ...overrides,
  });
}
const page = async (year = 2027) =>
  supportStatusPage({ basePath: '/kcc', year, status: await loadSupportStatus(db, year), message: '' });

test('두 스토어의 결제액, 환불액, 남은 금액 합산', async () => {
  await add({ paidKrw: 10000 });
  await add({ platform: 'android' });
  await add({ refundedKrw: 5000, fullyRefunded: true });
  const { totals } = await loadSupportStatus(db, 2027);
  assert.equal(totals.paidKrw, 20000);
  assert.equal(totals.refundedKrw, 5000);
  assert.equal(totals.netKrw, 15000);
  assert.equal(totals.supportCount, 2);
  const html = await page();
  assert.ok(html.includes('20,000원'));
  assert.ok(html.includes('15,000원'));
});

test('결제가 없는 해는 0원과 0번', async () => {
  const html = await page(2028);
  assert.ok(html.includes('0원'));
  assert.ok(html.includes('0번'));
});

test('결제가 있었던 해와 조회 중인 해를 선택지로 제공', async () => {
  await add();
  assert.deepEqual((await loadSupportStatus(db, 2028)).years, [2028, 2027]);
});

test('결제 상태 구분', async () => {
  const last = async () => (await loadSupportStatus(db, 2027)).recent[0].state;
  await add({ purchasedAt: new Date('2027-01-11') });
  assert.equal(await last(), '결제');
  await add({ purchasedAt: new Date('2027-01-12'), refundedKrw: 1000 });
  assert.equal(await last(), '부분 환불');
  await add({ purchasedAt: new Date('2027-01-13'), refundedKrw: 5000, fullyRefunded: true });
  assert.equal(await last(), '환불');
  await add({ purchasedAt: new Date('2027-01-14'), paidKrw: 0, currency: 'USD', reviewReason: 'currency' });
  assert.equal(await last(), '확인 필요');
});

test('테스트 결제는 목록에 표시하고 합계에서 제외', async () => {
  await add({ environment: 'sandbox' });
  const { totals, recent } = await loadSupportStatus(db, 2027);
  assert.equal(totals.paidKrw, 0);
  assert.equal(recent[0].test, true);
  assert.ok((await page()).includes('테스트'));
});

test('화면에 거래키가 나오지 않음', async () => {
  await add();
  assert.ok(!(await page()).includes('secret-key'));
});

test('공개 설정 기본값은 꺼짐이고 저장하면 켜짐', async () => {
  assert.equal((await loadSupportStatus(db, 2027)).countVisible, false);
  await saveCountVisible(db, true);
  assert.equal((await loadSupportStatus(db, 2027)).countVisible, true);
  assert.match(await page(), /name="countVisible"[^>]*checked/);
});

test('표가 없으면 API 서버 배포 안내', async () => {
  const missing = { query: async () => { throw Object.assign(new Error('x'), { code: '42P01' }); } };
  const status = await loadSupportStatus(missing, 2027);
  assert.equal(status, null);
  const html = supportStatusPage({ basePath: '/kcc', year: 2027, status, message: '' });
  assert.ok(html.includes('API 서버를 먼저 배포해 주세요'));
});

test('메시지는 HTML로 해석되지 않음', async () => {
  const status = await loadSupportStatus(db, 2027);
  const html = supportStatusPage({ basePath: '/kcc', year: 2027, status, message: '<script>x' });
  assert.ok(!html.includes('<script>x'));
});

test('Origin이 없거나 다르면 거부', () => {
  const req = (origin) => ({ headers: { host: 'admin.example.com', ...(origin && { origin }) } });
  assert.equal(isSameOrigin(req('https://admin.example.com')), true);
  assert.equal(isSameOrigin(req('https://evil.example.com')), false);
  assert.equal(isSameOrigin(req('null')), false);
  assert.equal(isSameOrigin(req()), false);
});
