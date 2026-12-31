import assert from 'node:assert/strict';
import { test } from 'node:test';

import { backfillApple } from '../src/support/backfill.js';

const purchase = {
  environment: 'production', transactionKey: 't1', paidKrw: 5000, refundedKrw: 0,
  observedAt: new Date('2027-01-10'), reviewReason: null,
};
const refund = { ...purchase, refundedKrw: 5000, observedAt: new Date('2027-01-12') };
const other = { ...purchase, transactionKey: 't2', paidKrw: 1000 };

function run(options) {
  const recorded = [];
  const tokens = [];
  const pages = {
    first: { notificationHistory: [{ signedPayload: 'refund' }, { signedPayload: 'test' }], hasMore: true, paginationToken: 'next' },
    next: { notificationHistory: [{ signedPayload: 'purchase' }, { signedPayload: 'other' }, { signedPayload: 'bad' }], hasMore: false },
  };
  const decoded = { refund, purchase, other, test: null };
  return backfillApple({
    client: {
      async getNotificationHistory(token) {
        tokens.push(token);
        return pages[token ?? 'first'];
      },
    },
    decode: async (payload) => {
      if (payload === 'bad') throw new Error('bad');
      return decoded[payload];
    },
    record: async (s) => recorded.push(s),
    from: new Date('2027-01-01'),
    to: new Date('2027-01-31'),
    ...options,
  }).then((result) => ({ result, recorded, tokens }));
}

test('모든 페이지를 읽고 거래별 마지막 상태로 합계 계산', async () => {
  const { result, tokens } = await run({ apply: false });
  assert.deepEqual(tokens, [null, 'next']);
  assert.deepEqual(result, {
    notifications: 5, transactions: 2, failed: 1, paidKrw: 6000, refundedKrw: 5000,
  });
});

test('apply가 없으면 저장하지 않음', async () => {
  assert.equal((await run({ apply: false })).recorded.length, 0);
});

test('apply면 해석된 알림을 모두 저장', async () => {
  assert.equal((await run({ apply: true })).recorded.length, 3);
});
