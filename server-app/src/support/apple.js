import {
  Environment,
  SignedDataVerifier,
  VerificationException,
  VerificationStatus,
} from '@apple/app-store-server-library';

import { supportProductIds } from './products.js';

const environments = { Production: 'production', Sandbox: 'sandbox' };
const fullPercentage = 100000;

export function appleTransactionToSnapshot(tx, { eventKey, eventType }) {
  const environment = environments[tx.environment];
  if (!environment || !supportProductIds.has(tx.productId)) return null;

  const reviewReason = appleReviewReason(tx);
  const paidKrw = reviewReason ? 0 : Math.round(tx.price / 1000);
  const refundPercentage =
    tx.revocationDate == null ? 0 : (tx.revocationPercentage ?? fullPercentage);

  return {
    platform: 'ios',
    environment,
    transactionKey: tx.transactionId,
    productId: tx.productId,
    purchasedAt: new Date(tx.purchaseDate),
    currency: tx.currency ?? null,
    paidKrw,
    refundedKrw: Math.round((paidKrw * refundPercentage) / fullPercentage),
    fullyRefunded: refundPercentage >= fullPercentage,
    reviewReason,
    observedAt: new Date(tx.signedDate),
    eventKey,
    eventType,
  };
}

function appleReviewReason(tx) {
  if (tx.offerType != null) return 'offer';
  if (tx.price == null) return 'price_missing';
  if (tx.currency !== 'KRW') return 'currency';
  if (tx.quantity !== 1) return 'quantity';
  return null;
}

export function createAppleVerifier({ bundleId, appAppleId, rootCas }) {
  const verifiers = [
    new SignedDataVerifier(rootCas, true, Environment.PRODUCTION, bundleId, appAppleId),
    new SignedDataVerifier(rootCas, true, Environment.SANDBOX, bundleId),
  ];
  return { decode: (signedPayload) => decodeWithVerifiers(verifiers, signedPayload) };
}

export async function decodeWithVerifiers([verifier, ...rest], signedPayload) {
  let notification;
  try {
    notification = await verifier.verifyAndDecodeNotification(signedPayload);
  } catch (error) {
    if (rest.length > 0 && isOtherEnvironment(error)) {
      return decodeWithVerifiers(rest, signedPayload);
    }
    throw error;
  }

  const signedTransaction = notification.data?.signedTransactionInfo;
  if (!signedTransaction) return null;

  const tx = await verifier.verifyAndDecodeTransaction(signedTransaction);
  return appleTransactionToSnapshot(tx, {
    eventKey: notification.notificationUUID,
    eventType: notification.notificationType,
  });
}

// Sandbox 알림에는 appAppleId가 없어 운영 검증이 환경 비교 전에 앱 식별자 오류로 실패
function isOtherEnvironment(error) {
  return (
    error instanceof VerificationException &&
    (error.status === VerificationStatus.INVALID_ENVIRONMENT ||
      error.status === VerificationStatus.INVALID_APP_IDENTIFIER)
  );
}
