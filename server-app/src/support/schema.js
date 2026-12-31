export async function ensureSupportSchema(db) {
  await db.query(`
    CREATE TABLE IF NOT EXISTS support_transactions (
      platform text NOT NULL,
      environment text NOT NULL,
      transaction_key text NOT NULL,
      product_id text NOT NULL,
      purchased_at timestamptz NOT NULL,
      currency text,
      paid_krw bigint NOT NULL,
      refunded_krw bigint NOT NULL,
      fully_refunded boolean NOT NULL,
      review_reason text,
      observed_at timestamptz NOT NULL,
      PRIMARY KEY (platform, environment, transaction_key),
      CHECK (platform IN ('ios', 'android')),
      CHECK (environment IN ('production', 'sandbox')),
      CHECK (refunded_krw >= 0 AND refunded_krw <= paid_krw)
    )
  `);

  await db.query(`
    CREATE TABLE IF NOT EXISTS support_transaction_events (
      event_key text PRIMARY KEY,
      platform text NOT NULL,
      transaction_key text NOT NULL,
      event_type text NOT NULL,
      received_at timestamptz NOT NULL DEFAULT now()
    )
  `);

  await db.query(`
    CREATE OR REPLACE VIEW support_year_totals AS
    SELECT
      EXTRACT(YEAR FROM purchased_at AT TIME ZONE 'Asia/Seoul')::int AS year,
      platform,
      (count(*) FILTER (
        WHERE NOT fully_refunded AND review_reason IS DISTINCT FROM 'offer'
      ))::int AS support_count,
      coalesce(sum(paid_krw) FILTER (WHERE review_reason IS NULL), 0)::bigint AS paid_krw,
      coalesce(sum(refunded_krw) FILTER (WHERE review_reason IS NULL), 0)::bigint AS refunded_krw,
      (count(*) FILTER (WHERE review_reason IS NOT NULL))::int AS review_count
    FROM support_transactions
    WHERE environment = 'production'
    GROUP BY 1, 2
  `);
}
