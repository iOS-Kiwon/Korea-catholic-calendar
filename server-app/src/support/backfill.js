export async function backfillApple({ client, decode, record, from, to, apply }) {
  const latest = new Map();
  const result = { notifications: 0, transactions: 0, failed: 0, paidKrw: 0, refundedKrw: 0 };
  let token = null;

  do {
    const page = await client.getNotificationHistory(token, {
      startDate: from.getTime(),
      endDate: to.getTime(),
    });
    for (const { signedPayload } of page.notificationHistory ?? []) {
      result.notifications += 1;
      let snapshot;
      try {
        snapshot = await decode(signedPayload);
      } catch {
        result.failed += 1;
        continue;
      }
      if (!snapshot) continue;
      if (apply) await record(snapshot);

      const key = `${snapshot.environment}:${snapshot.transactionKey}`;
      const previous = latest.get(key);
      if (!previous || previous.observedAt <= snapshot.observedAt) latest.set(key, snapshot);
    }
    token = page.hasMore ? page.paginationToken : null;
  } while (token);

  result.transactions = latest.size;
  for (const snapshot of latest.values()) {
    result.paidKrw += snapshot.paidKrw;
    result.refundedKrw += snapshot.refundedKrw;
  }
  return result;
}
