import {
  VerificationException,
  VerificationStatus,
} from '@apple/app-store-server-library';

import { getPublicSummary, recordSnapshot } from './ledger.js';

const prefix = '/kcc/v1/support';
const maxBodyBytes = 256 * 1024;

export function createSupportHandler({ db, appleVerifier, aggregationStart, log = console.error }) {
  return async (req, res, url) => {
    if (url.pathname === `${prefix}/summary`) {
      if (!allowMethod(req, res, 'GET')) return true;
      if (!db) {
        send(res, 503, { error: 'database_unavailable' });
        return true;
      }
      send(res, 200, await getPublicSummary(db, { now: new Date(), aggregationStart }));
      return true;
    }

    if (url.pathname === `${prefix}/notifications/apple`) {
      if (!allowMethod(req, res, 'POST')) return true;
      if (!db || !appleVerifier) {
        send(res, 503, { error: 'not_configured' });
        return true;
      }
      const status = await receiveAppleNotification(req, { db, appleVerifier, log });
      send(res, status, { ok: status === 200 }, status === 413 ? { connection: 'close' } : {});
      return true;
    }

    return false;
  };
}

async function receiveAppleNotification(req, { db, appleVerifier, log }) {
  const body = await readBody(req);
  if (body === null) return 413;

  const signedPayload = parseSignedPayload(body);
  if (!signedPayload) return 400;

  try {
    const snapshot = await appleVerifier.decode(signedPayload);
    if (snapshot) await recordSnapshot(db, snapshot);
    return 200;
  } catch (error) {
    if (error instanceof VerificationException) {
      log(`Apple support notification rejected: ${VerificationStatus[error.status]}`);
      return error.status === VerificationStatus.RETRYABLE_VERIFICATION_FAILURE ? 500 : 400;
    }
    log(`Apple support notification failed: ${error.code ?? error.name}`);
    return 500;
  }
}

async function readBody(req) {
  const chunks = [];
  let size = 0;
  return new Promise((resolve, reject) => {
    req.on('data', (chunk) => {
      size += chunk.length;
      if (size > maxBodyBytes) resolve(null);
      else chunks.push(chunk);
    });
    req.on('end', () => resolve(Buffer.concat(chunks).toString('utf8')));
    req.on('error', reject);
  });
}

function parseSignedPayload(body) {
  try {
    const { signedPayload } = JSON.parse(body);
    return typeof signedPayload === 'string' ? signedPayload : null;
  } catch {
    return null;
  }
}

function allowMethod(req, res, method) {
  if (req.method === method) return true;
  send(res, 405, { error: 'method_not_allowed' }, { allow: method });
  return false;
}

function send(res, status, body, headers = {}) {
  res.writeHead(status, {
    'content-type': 'application/json; charset=utf-8',
    'cache-control': 'no-store',
    ...headers,
  });
  res.end(JSON.stringify(body));
}
