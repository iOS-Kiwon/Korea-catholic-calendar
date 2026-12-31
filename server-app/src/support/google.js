import { supportProductIds } from './products.js';

const publisherApi = 'https://androidpublisher.googleapis.com/androidpublisher/v3';
const pubsubApi = 'https://pubsub.googleapis.com/v1';
const subscriptionProductType = 1;
const fullRefundType = 1;
const retryLimitMs = 24 * 60 * 60 * 1000;

export function googlePurchaseToSnapshot({ purchase, order, observedAt, eventKey, eventType }) {
  const item = purchase.productLineItem?.[0];
  if (!item || !supportProductIds.has(item.productId)) return null;

  const reviewReason = googleReviewReason(item.productOfferDetails, order.total);
  const canceledBeforeCharge = order.state === 'CANCELED';
  const paidKrw = reviewReason || canceledBeforeCharge ? 0 : wonAmount(order.total);
  const fullyRefunded = order.state === 'REFUNDED' || canceledBeforeCharge;

  return {
    platform: 'android',
    environment: purchase.testPurchaseContext ? 'sandbox' : 'production',
    transactionKey: order.orderId,
    productId: item.productId,
    purchasedAt: new Date(purchase.purchaseCompletionTime || order.createTime),
    currency: order.total?.currencyCode ?? null,
    paidKrw,
    refundedKrw: fullyRefunded ? paidKrw : Math.min(paidKrw, partialRefundKrw(order)),
    fullyRefunded,
    reviewReason,
    observedAt,
    eventKey,
    eventType,
  };
}

function googleReviewReason(offer, total) {
  if (offer?.offerId) return 'offer';
  if (!total) return 'price_missing';
  if (wonAmount(total) === 0 && !total.nanos) return 'offer';
  if (total.currencyCode !== 'KRW') return 'currency';
  if ((offer?.quantity ?? 1) !== 1) return 'quantity';
  return null;
}

function wonAmount(money) {
  return Number(money?.units ?? 0);
}

function partialRefundKrw(order) {
  if (order.state !== 'PARTIALLY_REFUNDED') return 0;
  return (order.orderHistory?.partialRefundEvents ?? [])
    .filter((event) => event.state === 'PROCESSED_SUCCESSFULLY')
    .reduce((sum, event) => sum + wonAmount(event.refundDetails?.total), 0);
}

export async function pullOnce(options) {
  const { request, subscription, log = console.error } = options;
  const { receivedMessages = [] } = await request(`${pubsubApi}/${subscription}:pull`, {
    method: 'POST',
    data: { maxMessages: 10 },
  });

  let completed = 0;
  for (const { ackId, message } of receivedMessages) {
    try {
      await processMessage(message, { ...options, log });
      await request(`${pubsubApi}/${subscription}:acknowledge`, {
        method: 'POST',
        data: { ackIds: [ackId] },
      });
      completed += 1;
    } catch (error) {
      log(`Google support message ${message?.messageId} failed: ${errorLabel(error)}`);
    }
  }
  return completed;
}

async function processMessage(message, options) {
  const event = parseEvent(message, options.packageName);
  if (!event) return;

  const isOld = Date.now() - Date.parse(message.publishTime) > retryLimitMs;
  try {
    await processEvent(event, message.messageId, isOld, options);
  } catch (error) {
    if (!isOld || error.status !== 404) throw error;
    options.log(`Google support message dropped after 404: ${event.type}`);
  }
}

async function processEvent(event, messageId, isOld, { request, record, packageName }) {
  const observedAt = new Date();
  const app = `${publisherApi}/applications/${packageName}`;
  const purchase = await request(
    `${app}/purchases/productsv2/tokens/${encodeURIComponent(event.purchaseToken)}`,
  );
  const orderId = purchase.orderId || event.orderId;
  if (!orderId || purchase.purchaseStateContext?.purchaseState === 'PENDING') return;

  const order = await request(`${app}/orders/${encodeURIComponent(orderId)}`);
  if (!isOld && isUnsettled(order, event)) {
    throw Object.assign(new Error('order is not settled'), { code: 'ORDER_NOT_SETTLED' });
  }
  if (order.state === 'PENDING') return;

  const snapshot = googlePurchaseToSnapshot({
    purchase,
    order: { ...order, orderId },
    observedAt,
    eventKey: `google:${messageId}`,
    eventType: event.type,
  });
  if (snapshot) await record(snapshot);
}

function isUnsettled(order, event) {
  if (order.state === 'PENDING' || order.state === 'PENDING_REFUND') return true;
  return event.fullRefund && order.state !== 'REFUNDED' && order.state !== 'CANCELED';
}

function parseEvent(message, packageName) {
  let body;
  try {
    body = JSON.parse(Buffer.from(message.data, 'base64').toString('utf8'));
  } catch {
    return null;
  }
  if (body?.packageName !== packageName) return null;

  const oneTime = body.oneTimeProductNotification;
  if (oneTime?.purchaseToken) {
    return {
      purchaseToken: oneTime.purchaseToken,
      type: oneTime.notificationType === 1 ? 'ONE_TIME_PRODUCT_PURCHASED' : 'ONE_TIME_PRODUCT_CANCELED',
    };
  }

  const voided = body.voidedPurchaseNotification;
  if (voided?.purchaseToken && voided.productType !== subscriptionProductType) {
    return {
      purchaseToken: voided.purchaseToken,
      orderId: voided.orderId,
      fullRefund: voided.refundType === fullRefundType,
      type: 'VOIDED_PURCHASE',
    };
  }
  return null;
}

// 요청 오류 메시지에는 결제 토큰이 든 URL이 포함될 수 있음
function errorLabel(error) {
  return String(error.status ?? error.code ?? error.name);
}

export function startGooglePull(options) {
  const { log = console.error, retryDelayMs = 60_000 } = options;
  const controller = new AbortController();
  const { signal } = controller;
  const request = (url, requestOptions = {}) =>
    options.request(url, { ...requestOptions, signal });

  const loop = (async () => {
    while (!signal.aborted) {
      let delay = retryDelayMs;
      try {
        const completed = await pullOnce({ ...options, request });
        if (completed > 0) delay = 0;
      } catch (error) {
        if (!signal.aborted) log(`Google support pull failed: ${errorLabel(error)}`);
      }
      await wait(delay, signal);
    }
  })();

  return {
    async stop() {
      controller.abort();
      await loop;
    },
  };
}

function wait(ms, signal) {
  if (ms === 0 || signal.aborted) return Promise.resolve();
  return new Promise((resolve) => {
    const finish = () => {
      clearTimeout(timer);
      signal.removeEventListener('abort', finish);
      resolve();
    };
    const timer = setTimeout(finish, ms);
    signal.addEventListener('abort', finish);
  });
}
