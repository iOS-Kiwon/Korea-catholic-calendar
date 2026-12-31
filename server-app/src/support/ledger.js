const koreaOffsetMs = 9 * 60 * 60 * 1000;

export async function recordSnapshot(db, snapshot) {
  const client = await db.connect();
  let connectionError;
  const onError = (error) => { connectionError = error; };
  client.on('error', onError);
  try {
    await client.query('BEGIN');
    const result = await client.query(
      `
        INSERT INTO support_transactions (
          platform, environment, transaction_key, product_id, purchased_at,
          currency, paid_krw, refunded_krw, fully_refunded, review_reason, observed_at
        )
        VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)
        ON CONFLICT (platform, environment, transaction_key) DO UPDATE SET
          product_id = EXCLUDED.product_id,
          purchased_at = EXCLUDED.purchased_at,
          currency = EXCLUDED.currency,
          paid_krw = EXCLUDED.paid_krw,
          refunded_krw = EXCLUDED.refunded_krw,
          fully_refunded = EXCLUDED.fully_refunded,
          review_reason = EXCLUDED.review_reason,
          observed_at = EXCLUDED.observed_at
        WHERE support_transactions.observed_at <= EXCLUDED.observed_at
      `,
      [
        snapshot.platform,
        snapshot.environment,
        snapshot.transactionKey,
        snapshot.productId,
        snapshot.purchasedAt,
        snapshot.currency,
        snapshot.paidKrw,
        snapshot.refundedKrw,
        snapshot.fullyRefunded,
        snapshot.reviewReason,
        snapshot.observedAt,
      ],
    );
    await client.query(
      `
        INSERT INTO support_transaction_events (
          event_key, platform, transaction_key, event_type
        )
        VALUES ($1, $2, $3, $4)
        ON CONFLICT (event_key) DO NOTHING
      `,
      [snapshot.eventKey, snapshot.platform, snapshot.transactionKey, snapshot.eventType],
    );
    await client.query('COMMIT');
    return result.rowCount === 0 ? 'stale' : 'saved';
  } catch (error) {
    await client.query('ROLLBACK').catch((rollbackError) => {
      connectionError ??= rollbackError;
    });
    throw error;
  } finally {
    client.off('error', onError);
    client.release(connectionError);
  }
}

export async function getPublicSummary(db, { now, aggregationStart }) {
  const year = new Date(now.getTime() + koreaOffsetMs).getUTCFullYear();
  const yearStart = new Date(Date.UTC(year, 0, 1) - koreaOffsetMs);
  const { rows } = await db.query(
    `
      SELECT
        (SELECT coalesce(sum(support_count), 0)::int
         FROM support_year_totals WHERE year = $1) AS count,
        (SELECT value_json -> 'countVisible' = 'true'::jsonb
         FROM app_metadata WHERE key = 'support') AS visible
    `,
    [year],
  );

  return {
    year,
    count: rows[0].visible ? rows[0].count : null,
    aggregationStartedAt: new Date(
      Math.max(yearStart.getTime(), aggregationStart.getTime()),
    ).toISOString(),
    asOf: now.toISOString(),
  };
}
