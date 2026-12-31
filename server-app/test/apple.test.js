import assert from 'node:assert/strict';
import fs from 'node:fs';
import { test } from 'node:test';

import {
  VerificationException,
  VerificationStatus,
} from '@apple/app-store-server-library';

import {
  appleTransactionToSnapshot,
  createAppleVerifier,
  decodeWithVerifiers,
} from '../src/support/apple.js';

const tx = {
  transactionId: '1',
  productId: 'kcc.support.learning',
  bundleId: 'com.sidore.catholiccalendar',
  environment: 'Production',
  purchaseDate: 1799500000000,
  signedDate: 1799500001000,
  price: 5500000,
  currency: 'KRW',
  quantity: 1,
};
const ev = { eventKey: 'n1', eventType: 'ONE_TIME_CHARGE' };
const convert = (overrides) => appleTransactionToSnapshot({ ...tx, ...overrides }, ev);

test('KRW 1000배 값을 원으로 변환', () => {
  assert.deepEqual(convert(), {
    platform: 'ios',
    environment: 'production',
    transactionKey: '1',
    productId: 'kcc.support.learning',
    purchasedAt: new Date(1799500000000),
    currency: 'KRW',
    paidKrw: 5500,
    refundedKrw: 0,
    fullyRefunded: false,
    reviewReason: null,
    observedAt: new Date(1799500001000),
    eventKey: 'n1',
    eventType: 'ONE_TIME_CHARGE',
  });
});

test('비율 없는 환불은 전액 환불', () => {
  const s = convert({ revocationDate: 1 });
  assert.equal(s.refundedKrw, 5500);
  assert.equal(s.fullyRefunded, true);
});

test('50% 환불', () => {
  const s = convert({ revocationDate: 1, revocationPercentage: 50000 });
  assert.equal(s.refundedKrw, 2750);
  assert.equal(s.fullyRefunded, false);
});

test('USD는 확인 필요이고 전액 환불 여부는 유지', () => {
  const s = convert({ currency: 'USD', revocationDate: 1 });
  assert.equal(s.reviewReason, 'currency');
  assert.equal(s.paidKrw, 0);
  assert.equal(s.refundedKrw, 0);
  assert.equal(s.fullyRefunded, true);
});

test('수량, 할인 코드, 가격 누락은 확인 필요', () => {
  assert.equal(convert({ quantity: 2 }).reviewReason, 'quantity');
  assert.equal(convert({ offerType: 3 }).reviewReason, 'offer');
  assert.equal(convert({ price: undefined }).reviewReason, 'price_missing');
});

test('다른 상품과 알 수 없는 환경은 무시', () => {
  assert.equal(convert({ productId: 'other' }), null);
  assert.equal(convert({ environment: 'Xcode' }), null);
});

test('Sandbox 환경 구분', () => {
  assert.equal(convert({ environment: 'Sandbox' }).environment, 'sandbox');
});

function verifier(result) {
  return {
    async verifyAndDecodeNotification() {
      if (result instanceof Error) throw result;
      return result;
    },
    async verifyAndDecodeTransaction() {
      return { ...tx, environment: 'Sandbox' };
    },
  };
}
const notification = {
  notificationUUID: 'uuid',
  notificationType: 'REFUND',
  data: { signedTransactionInfo: 'signed' },
};

for (const status of ['INVALID_APP_IDENTIFIER', 'INVALID_ENVIRONMENT']) {
  test(`운영 검증이 ${status}이면 Sandbox로 재검증`, async () => {
    const s = await decodeWithVerifiers(
      [verifier(new VerificationException(VerificationStatus[status])), verifier(notification)],
      'payload',
    );
    assert.equal(s.environment, 'sandbox');
    assert.equal(s.eventKey, 'uuid');
    assert.equal(s.eventType, 'REFUND');
  });
}

test('서명 오류는 Sandbox로 넘기지 않고 거부', async () => {
  await assert.rejects(
    decodeWithVerifiers(
      [
        verifier(new VerificationException(VerificationStatus.VERIFICATION_FAILURE)),
        verifier(notification),
      ],
      'payload',
    ),
    VerificationException,
  );
});

test('거래 정보가 없는 TEST 알림은 null', async () => {
  const test = { notificationUUID: 'u', notificationType: 'TEST', data: {} };
  assert.equal(await decodeWithVerifiers([verifier(test)], 'payload'), null);
});

test('위조한 payload는 거부', async () => {
  const real = createAppleVerifier({
    bundleId: 'com.sidore.catholiccalendar',
    appAppleId: 123,
    rootCas: [fs.readFileSync(new URL('../certs/AppleRootCA-G3.cer', import.meta.url))],
  });
  const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
  const forged = [
    encode({ alg: 'ES256', x5c: ['a', 'b', 'c'] }),
    encode({ ...notification, signedDate: Date.now() }),
    'c2ln',
  ].join('.');
  await assert.rejects(real.decode(forged), VerificationException);
  await assert.rejects(real.decode('a.b.c'), VerificationException);
});
