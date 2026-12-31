const productNames = {
  'kcc.support.small_kindness': '작은 나눔 한 잔',
  'kcc.support.learning': '아이들의 배움 응원',
  'kcc.support.tomorrow': '내일을 밝히는 마음',
};
const platformNames = { ios: 'App Store', android: 'Google Play' };
const reviewReasons = {
  currency: '외화 결제',
  quantity: '수량이 1개가 아님',
  offer: '할인 또는 무료 코드',
  price_missing: '금액 정보 없음',
};
const undefinedTable = '42P01';

export async function loadSupportStatus(db, year) {
  try {
    const totals = await db.query(
      `SELECT platform, support_count, paid_krw, refunded_krw, review_count
       FROM support_year_totals WHERE year = $1 ORDER BY platform DESC`,
      [year],
    );
    const years = await db.query('SELECT DISTINCT year FROM support_year_totals');
    const recent = await db.query(
      `SELECT platform, environment, product_id, purchased_at, currency,
              paid_krw, refunded_krw, fully_refunded, review_reason
       FROM support_transactions
       WHERE EXTRACT(YEAR FROM purchased_at AT TIME ZONE 'Asia/Seoul') = $1
       ORDER BY purchased_at DESC
       LIMIT 50`,
      [year],
    );
    const setting = await db.query(
      `SELECT value_json FROM app_metadata WHERE key = 'support'`,
    );

    const platforms = totals.rows.map(toTotals);
    return {
      totals: { ...sumTotals(platforms), platforms },
      years: [...new Set([year, ...years.rows.map((row) => row.year)])].sort((a, b) => b - a),
      recent: recent.rows.map(toRecent),
      countVisible: setting.rows[0]?.value_json?.countVisible === true,
    };
  } catch (error) {
    if (error.code === undefinedTable) return null;
    throw error;
  }
}

function toTotals(row) {
  const paidKrw = Number(row.paid_krw);
  const refundedKrw = Number(row.refunded_krw);
  return {
    platform: row.platform,
    paidKrw,
    refundedKrw,
    netKrw: paidKrw - refundedKrw,
    supportCount: row.support_count,
    reviewCount: row.review_count,
  };
}

function sumTotals(platforms) {
  const keys = ['paidKrw', 'refundedKrw', 'netKrw', 'supportCount', 'reviewCount'];
  return Object.fromEntries(
    keys.map((key) => [key, platforms.reduce((sum, item) => sum + item[key], 0)]),
  );
}

function toRecent(row) {
  return {
    platform: row.platform,
    test: row.environment === 'sandbox',
    productId: row.product_id,
    purchasedAt: row.purchased_at,
    currency: row.currency,
    paidKrw: Number(row.paid_krw),
    refundedKrw: Number(row.refunded_krw),
    reviewReason: row.review_reason,
    state: transactionState(row),
  };
}

function transactionState(row) {
  if (row.fully_refunded) return '환불';
  if (row.review_reason) return '확인 필요';
  if (Number(row.refunded_krw) > 0) return '부분 환불';
  return '결제';
}

export async function saveCountVisible(db, visible) {
  await db.query(
    `
      INSERT INTO app_metadata (key, value_json, updated_at)
      VALUES ('support', $1::jsonb, now())
      ON CONFLICT (key)
      DO UPDATE SET value_json = EXCLUDED.value_json, updated_at = now()
    `,
    [JSON.stringify({ countVisible: visible })],
  );
}

export function isSameOrigin(req) {
  try {
    return new URL(req.headers.origin).host === req.headers.host;
  } catch {
    return false;
  }
}

export function supportStatusPage({ basePath, year, status, message }) {
  if (!status) {
    return '<div class="empty">후원 기록 표가 아직 없습니다. API 서버를 먼저 배포해 주세요.</div>';
  }

  const { totals, years, recent, countVisible } = status;
  return `
    ${message ? `<div class="message">${escapeHtml(message)}</div>` : ''}
    <div class="editor">
      <form class="toolbar" method="get" action="${basePath}/support">
        <label>연도
          <select name="year" onchange="this.form.submit()">
            ${years.map((item) => `<option value="${item}"${item === year ? ' selected' : ''}>${item}년</option>`).join('')}
          </select>
        </label>
        <noscript><button type="submit">보기</button></noscript>
      </form>
      <section class="settings-section">
        <div>
          <h2>총 결제액 ${won(totals.paidKrw)} · 환불 ${won(totals.refundedKrw)} · 남은 금액 ${won(totals.netKrw)} · 응원 ${totals.supportCount.toLocaleString('ko-KR')}번</h2>
          <div class="sub">스토어 수수료와 세금을 빼기 전 금액입니다. 실제 입금액은 스토어 정산 보고서에서 확인하세요.</div>
        </div>
        <table>
          <thead><tr><th>스토어</th><th>총 결제액</th><th>환불액</th><th>남은 금액</th><th>응원 횟수</th><th>확인 필요</th></tr></thead>
          <tbody>
            ${totals.platforms.map((item) => totalsRow(platformNames[item.platform], item)).join('')}
            ${totalsRow('<strong>합계</strong>', totals)}
          </tbody>
        </table>
        <div class="sub">확인 필요 결제는 금액 합계에 들어가지 않습니다. 할인 또는 무료 코드 결제는 응원 횟수에서도 빠집니다.</div>
      </section>
      <section class="settings-section">
        <div><h2>최근 결제</h2><div class="sub">최대 50건입니다. 테스트 결제는 합계에 들어가지 않습니다.</div></div>
        ${recentTable(recent)}
      </section>
      <form class="settings-section" method="post" action="${basePath}/support/visibility">
        <div class="settings-row">
          <div class="settings-row-label">
            <h2>앱에 올해 함께한 마음 횟수 공개</h2>
            <div class="sub">켜면 앱에 응원 횟수만 표시됩니다. 금액은 공개되지 않습니다.</div>
          </div>
          <label class="switch" aria-label="앱에 응원 횟수 공개">
            <input type="checkbox" name="countVisible" value="1" role="switch" ${countVisible ? 'checked' : ''}>
            <span class="switch-track"></span>
          </label>
        </div>
        <div class="editor-actions"><button type="submit">적용</button></div>
      </form>
    </div>`;
}

function totalsRow(label, item) {
  return `<tr>
    <td>${label}</td>
    <td>${won(item.paidKrw)}</td>
    <td>${won(item.refundedKrw)}</td>
    <td>${won(item.netKrw)}</td>
    <td>${item.supportCount.toLocaleString('ko-KR')}번</td>
    <td>${item.reviewCount.toLocaleString('ko-KR')}건</td>
  </tr>`;
}

function recentTable(recent) {
  if (recent.length === 0) return '<div class="empty">결제 기록이 없습니다.</div>';
  return `<table>
    <thead><tr><th>시각</th><th>스토어</th><th>상품</th><th>금액</th><th>환불액</th><th>상태</th></tr></thead>
    <tbody>${recent.map(recentRow).join('')}</tbody>
  </table>`;
}

function recentRow(item) {
  const amount = item.reviewReason
    ? `${reviewReasons[item.reviewReason] || item.reviewReason}${item.currency ? ` (${item.currency})` : ''}`
    : won(item.paidKrw);
  const time = item.purchasedAt.toLocaleString('ko-KR', { timeZone: 'Asia/Seoul' });
  return `<tr>
    <td>${escapeHtml(time)}</td>
    <td>${escapeHtml(platformNames[item.platform])}</td>
    <td>${escapeHtml(productNames[item.productId] || item.productId)}</td>
    <td>${escapeHtml(amount)}</td>
    <td>${won(item.refundedKrw)}</td>
    <td>${item.state}${item.test ? ' (테스트)' : ''}</td>
  </tr>`;
}

function won(value) {
  return `${value.toLocaleString('ko-KR')}원`;
}

function escapeHtml(value) {
  return String(value)
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');
}
