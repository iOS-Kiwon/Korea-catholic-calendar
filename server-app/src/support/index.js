import fs from 'node:fs';
import { GoogleAuth } from 'google-auth-library';

import { createAppleVerifier } from './apple.js';
import { startGooglePull } from './google.js';
import { createSupportHandler } from './http.js';
import { recordSnapshot } from './ledger.js';
import { packageName } from './products.js';
import { ensureSupportSchema } from './schema.js';

const defaultAggregationStart = '2027-01-01T00:00:00+09:00';
const googleScopes = [
  'https://www.googleapis.com/auth/androidpublisher',
  'https://www.googleapis.com/auth/pubsub',
];

export function createSupport({ db, env, log = console.warn }) {
  const appleVerifier = appleVerifierFromEnv(env, log);
  const googleEnabled = isGoogleConfigured(env, log);
  let pull = null;

  return {
    handle: createSupportHandler({
      db,
      appleVerifier,
      aggregationStart: aggregationStartFromEnv(env, log),
    }),
    async prepareStorage() {
      try {
        await ensureSupportSchema(db);
      } catch (error) {
        log(`Support storage is unavailable: ${error.message}`);
      }
    },
    start() {
      if (!db || !googleEnabled) return;
      pull = startGooglePull({
        request: createGoogleRequest(env.GOOGLE_APPLICATION_CREDENTIALS),
        record: (snapshot) => recordSnapshot(db, snapshot),
        subscription: env.GOOGLE_PUBSUB_SUBSCRIPTION,
        packageName,
      });
    },
    async stop() {
      await pull?.stop();
    },
  };
}

export function appleVerifierFromEnv(env, log) {
  const appAppleId = Number(env.APPLE_APP_ID);
  if (!Number.isInteger(appAppleId) || appAppleId <= 0) {
    log('Apple support notifications are disabled: APPLE_APP_ID is not set.');
    return null;
  }
  return createAppleVerifier({
    bundleId: packageName,
    appAppleId,
    rootCas: [fs.readFileSync(new URL('../../certs/AppleRootCA-G3.cer', import.meta.url))],
  });
}

function isGoogleConfigured(env, log) {
  if (env.GOOGLE_PUBSUB_SUBSCRIPTION && fs.existsSync(env.GOOGLE_APPLICATION_CREDENTIALS || '')) {
    return true;
  }
  log('Google support notifications are disabled: subscription or credentials file is missing.');
  return false;
}

function aggregationStartFromEnv(env, log) {
  const value = env.SUPPORT_AGGREGATION_START || defaultAggregationStart;
  const date = new Date(value);
  if (!Number.isNaN(date.getTime())) return date;
  log('SUPPORT_AGGREGATION_START is invalid. The default is used.');
  return new Date(defaultAggregationStart);
}

function createGoogleRequest(keyFilename) {
  const auth = new GoogleAuth({ keyFilename, scopes: googleScopes });
  return async (url, options = {}) => {
    const client = await auth.getClient();
    const response = await client.request({ url, timeout: 90_000, ...options });
    return response.data;
  };
}
