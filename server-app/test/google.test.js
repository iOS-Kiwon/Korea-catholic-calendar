import assert from 'node:assert/strict';
import { test } from 'node:test';

import {
  googlePurchaseToSnapshot,
  pullOnce,
  startGooglePull,
} from '../src/support/google.js';

const won = (units) => ({ currencyCode: 'KRW', units: String(units) });
const purchase = {
  orderId: 'GPA.1',
  purchaseCompletionTime: '2027-01-10T00:00:00Z',
  purchaseStateContext: { purchaseState: 'PURCHASED' },
  productLineItem: [
    { productId: 'kcc.support.learning', productOfferDetails: { quantity: 1 } },
  ],
};
const order = { orderId: 'GPA.1', state: 'PROCESSED', total: won(5500) };
const observedAt = new Date('2027-01-10T00:00:01Z');

const convert = (p = {}, o = {}) =>
  googlePurchaseToSnapshot({
    purchase: { ...purchase, ...p },
    order: { ...order, ...o },
    observedAt,
    eventKey: 'google:m1',
    eventType: 'ONE_TIME_PRODUCT_PURCHASED',
  });
const withOffer = (details) => ({
  productLineItem: [{ productId: 'kcc.support.learning', productOfferDetails: details }],
});

test('order.total을 결제액으로 사용', () => {
  assert.deepEqual(convert(), {
    platform: 'android',
    environment: 'production',
    transactionKey: 'GPA.1',
    productId: 'kcc.support.learning',
    purchasedAt: new Date('2027-01-10T00:00:00Z'),
    currency: 'KRW',
    paidKrw: 5500,
    refundedKrw: 0,
    fullyRefunded: false,
    reviewReason: null,
    observedAt,
    eventKey: 'google:m1',
    eventType: 'ONE_TIME_PRODUCT_PURCHASED',
  });
});

test('부분 환불은 처리 완료된 것만 합산', () => {
  const s = convert({}, {
    state: 'PARTIALLY_REFUNDED',
    orderHistory: {
      partialRefundEvents: [
        { state: 'PENDING', refundDetails: { total: won(1000) } },
        { state: 'PROCESSED_SUCCESSFULLY', refundDetails: { total: won(2000) } },
      ],
    },
  });
  assert.equal(s.refundedKrw, 2000);
  assert.equal(s.fullyRefunded, false);
});

test('전액 환불은 남은 금액 0', () => {
  const s = convert({}, { state: 'REFUNDED' });
  assert.equal(s.paidKrw, 5500);
  assert.equal(s.refundedKrw, 5500);
  assert.equal(s.fullyRefunded, true);
});

test('돈이 나가기 전에 취소된 주문은 결제액과 환불액에 모두 없음', () => {
  const s = convert({}, { state: 'CANCELED' });
  assert.equal(s.paidKrw, 0);
  assert.equal(s.refundedKrw, 0);
  assert.equal(s.fullyRefunded, true);
});

test('외화 전액 환불도 환불 여부 유지', () => {
  const s = convert({}, { state: 'REFUNDED', total: { currencyCode: 'USD', units: '4' } });
  assert.equal(s.reviewReason, 'currency');
  assert.equal(s.paidKrw, 0);
  assert.equal(s.refundedKrw, 0);
  assert.equal(s.fullyRefunded, true);
});

test('수량, 할인, 0원 결제, 금액 누락은 확인 필요', () => {
  assert.equal(convert(withOffer({ quantity: 2 })).reviewReason, 'quantity');
  assert.equal(convert(withOffer({ quantity: 1, offerId: 'sale' })).reviewReason, 'offer');
  assert.equal(convert({}, { total: { currencyCode: 'KRW' } }).reviewReason, 'offer');
  assert.equal(convert({}, { total: undefined }).reviewReason, 'price_missing');
});

test('라이선스 테스트 결제는 sandbox', () => {
  assert.equal(convert({ testPurchaseContext: { fopType: 'TEST' } }).environment, 'sandbox');
});

test('다른 상품은 무시', () => {
  assert.equal(convert({ productLineItem: [{ productId: 'other' }] }), null);
});

const subscription = 'projects/p/subscriptions/s';
const purchased = {
  packageName: 'com.sidore.catholiccalendar',
  oneTimeProductNotification: { notificationType: 1, purchaseToken: 'secret-token' },
};
const message = (id, data, publishTime = new Date().toISOString()) => ({
  ackId: `ack-${id}`,
  message: {
    messageId: id,
    publishTime,
    data: Buffer.from(typeof data === 'string' ? data : JSON.stringify(data)).toString('base64'),
  },
});

function harness(messages, { purchaseResult = purchase, orderResult = order, record } = {}) {
  const acked = [];
  const records = [];
  const urls = [];
  const logs = [];
  const run = () =>
    pullOnce({
      subscription,
      packageName: 'com.sidore.catholiccalendar',
      log: (...args) => logs.push(args.join(' ')),
      record: record || (async (s) => records.push(s)),
      request: async (url, options = {}) => {
        urls.push(url);
        if (url.endsWith(':pull')) return { receivedMessages: messages };
        if (url.endsWith(':acknowledge')) {
          acked.push(...options.data.ackIds);
          return {};
        }
        if (url.includes('/orders/')) return orderResult;
        if (purchaseResult instanceof Error) throw purchaseResult;
        return purchaseResult;
      },
    });
  return { run, acked, records, urls, logs };
}

test('구매 알림을 조회해 저장한 뒤 ack', async () => {
  const h = harness([message('1', purchased)]);
  assert.equal(await h.run(), 1);
  assert.equal(h.records.length, 1);
  assert.equal(h.records[0].eventKey, 'google:1');
  assert.deepEqual(h.acked, ['ack-1']);
  assert.ok(h.urls.some((url) => url.endsWith('/purchases/productsv2/tokens/secret-token')));
});

test('결제 대기와 주문번호 없는 보상 지급은 저장 없이 ack', async () => {
  for (const purchaseResult of [
    { ...purchase, purchaseStateContext: { purchaseState: 'PENDING' } },
    { ...purchase, orderId: undefined },
  ]) {
    const h = harness([message('1', purchased)], { purchaseResult });
    await h.run();
    assert.equal(h.records.length, 0);
    assert.deepEqual(h.acked, ['ack-1']);
  }
});

test('무효화 알림도 주문을 다시 조회해 저장', async () => {
  const h = harness([
    message('1', {
      packageName: 'com.sidore.catholiccalendar',
      voidedPurchaseNotification: { purchaseToken: 't', orderId: 'GPA.1', productType: 2 },
    }),
  ]);
  await h.run();
  assert.equal(h.records.length, 1);
  assert.equal(h.records[0].eventType, 'VOIDED_PURCHASE');
});

test('구독 무효화, 테스트 알림, 다른 앱은 조회 없이 ack', async () => {
  const h = harness([
    message('1', {
      packageName: 'com.sidore.catholiccalendar',
      voidedPurchaseNotification: { purchaseToken: 't', productType: 1 },
    }),
    message('2', { packageName: 'com.sidore.catholiccalendar', testNotification: {} }),
    message('3', { ...purchased, packageName: 'other' }),
  ]);
  await h.run();
  assert.deepEqual(h.acked, ['ack-1', 'ack-2', 'ack-3']);
  assert.equal(h.urls.filter((url) => url.includes('androidpublisher')).length, 0);
});

test('저장이 실패하면 ack하지 않고 다음 메시지 처리', async () => {
  let calls = 0;
  const h = harness([message('1', purchased), message('2', purchased)], {
    record: async () => {
      calls += 1;
      if (calls === 1) throw new Error('db down');
    },
  });
  assert.equal(await h.run(), 1);
  assert.deepEqual(h.acked, ['ack-2']);
});

test('해석할 수 없는 메시지는 ack하고 다음 메시지 처리', async () => {
  const h = harness([message('1', 'not json'), message('2', 'null'), message('3', purchased)]);
  await h.run();
  assert.deepEqual(h.acked, ['ack-1', 'ack-2', 'ack-3']);
  assert.equal(h.records.length, 1);
});

const twoDaysAgo = new Date(Date.now() - 2 * 24 * 60 * 60 * 1000).toISOString();
const voided = {
  packageName: 'com.sidore.catholiccalendar',
  voidedPurchaseNotification: {
    purchaseToken: 't', orderId: 'GPA.1', productType: 2, refundType: 1,
  },
};

for (const [name, data, state] of [
  ['환불 처리 중인 주문', voided, 'PENDING_REFUND'],
  ['결제됐지만 아직 대기로 보이는 주문', purchased, 'PENDING'],
  ['전액 환불 알림인데 아직 환불로 보이지 않는 주문', voided, 'PROCESSED'],
]) {
  test(`${name}은 ack하지 않고 다시 확인`, async () => {
    const h = harness([message('1', data)], { orderResult: { ...order, state } });
    await h.run();
    assert.deepEqual(h.acked, []);
    assert.equal(h.records.length, 0);
  });
}

test('하루가 지나도 환불 상태가 바뀌지 않으면 그대로 저장하고 ack', async () => {
  const h = harness([message('1', voided, twoDaysAgo)]);
  await h.run();
  assert.equal(h.records.length, 1);
  assert.deepEqual(h.acked, ['ack-1']);
});

test('조회할 수 없는 결제는 하루 동안 재시도한 뒤 기록하고 ack', async () => {
  const purchaseResult = Object.assign(new Error('x'), { status: 404 });
  const recent = harness([message('1', purchased)], { purchaseResult });
  await recent.run();
  assert.deepEqual(recent.acked, []);

  const old = harness([message('1', purchased, twoDaysAgo)], { purchaseResult });
  await old.run();
  assert.deepEqual(old.acked, ['ack-1']);
  assert.ok(old.logs[0].includes('ONE_TIME_PRODUCT_PURCHASED'));
});

test('권한 오류는 하루가 지나도 ack하지 않음', async () => {
  const purchaseResult = Object.assign(new Error('x'), { status: 403 });
  const h = harness([message('1', purchased, twoDaysAgo)], { purchaseResult });
  await h.run();
  assert.deepEqual(h.acked, []);
});

test('조회 오류 로그에 결제 토큰이 없음', async () => {
  const error = Object.assign(new Error('request to /tokens/secret-token failed'), { status: 503 });
  const h = harness([message('1', purchased)], { purchaseResult: error });
  await h.run();
  assert.deepEqual(h.acked, []);
  assert.equal(h.logs.length, 1);
  assert.ok(!h.logs[0].includes('secret-token'));
  assert.ok(h.logs[0].includes('503'));
});

test('수신 요청이 실패해도 계속 시도하고 stop으로 종료', async () => {
  let pulls = 0;
  let resolveSecond;
  const second = new Promise((resolve) => { resolveSecond = resolve; });
  const pull = startGooglePull({
    subscription,
    packageName: 'com.sidore.catholiccalendar',
    log: () => {},
    retryDelayMs: 1,
    record: async () => {},
    request: async (url, { signal }) => {
      pulls += 1;
      if (pulls === 1) throw new Error('offline');
      resolveSecond();
      return new Promise((_, reject) => {
        signal.addEventListener('abort', () => reject(new Error('aborted')));
      });
    },
  });
  await second;
  await pull.stop();
  assert.equal(pulls, 2);
});
