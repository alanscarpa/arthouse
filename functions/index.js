// Arthouse's server: the list of art, orders for prints, Stripe's payment page, and handing paid
// orders to the printer. Previews never touch it; only an order sends a photo off the phone.
//
// Every address the phone calls needs a Firebase sign-in token (a silent guest account) and an App
// Check token from the real app. Stripe's webhook needs Stripe's signature instead.

import { onRequest } from 'firebase-functions/v2/https';
import { onSchedule } from 'firebase-functions/v2/scheduler';
import { defineSecret, defineString, defineInt } from 'firebase-functions/params';
import { initializeApp } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { getAppCheck } from 'firebase-admin/app-check';
import { getFirestore, FieldValue } from 'firebase-admin/firestore';
import { getStorage } from 'firebase-admin/storage';
import Stripe from 'stripe';
import { createOrders } from './orders.js';
import { createApi } from './api.js';
import { createArt } from './art.js';
import { lumaprints, pretend, codesFrom } from './printer.js';
import { modeOf } from './mode.js';
import { pricesFrom } from './catalog.js';
import { pointsFrom } from './rows.js';
import { log, traced, why } from './log.js';

initializeApp();

const REGION = 'us-central1';
const STRIPE_KEY = defineSecret('STRIPE_KEY');
const STRIPE_WEBHOOK_SECRET = defineSecret('STRIPE_WEBHOOK_SECRET');
const LUMAPRINTS_KEY = defineSecret('LUMAPRINTS_KEY'); // from the sandbox while SELLING is test
const LUMAPRINTS_SECRET = defineSecret('LUMAPRINTS_SECRET');
const SECRETS = [STRIPE_KEY, STRIPE_WEBHOOK_SECRET, LUMAPRINTS_KEY, LUMAPRINTS_SECRET];

const SELLING = defineString('SELLING', { default: 'off' }); // off, test or live (mode.js)
const PRINTER = defineString('PRINTER', { default: 'pretend' }); // pretend or lumaprints
const PRINT_CODES = defineString('PRINT_CODES', { default: '' }); // the printer's own product numbers (tools/print-codes.js finds them)
const LUMAPRINTS_STORE = defineInt('LUMAPRINTS_STORE', { default: 0 }); // the store's number there
const PRICES = defineString('PRICES', { default: '' }); // cents, with shipping (catalog.js, pricesFrom)
const SALES_TAX = defineString('SALES_TAX', { default: 'off' }); // on: Stripe Tax adds it at checkout
const REQUIRE_APP_CHECK = defineString('REQUIRE_APP_CHECK', { default: 'true' });
const ORDERS_PER_PERSON = defineInt('ORDERS_PER_PERSON', { default: 10 }); // a day, paid or not
const ORDERS_PER_DAY = defineInt('ORDERS_PER_DAY', { default: 200 }); // everyone together
const LIKED_PER_PERSON = defineInt('LIKED_PER_PERSON', { default: 40 }); // a day, each up to 300 pieces
const TOP_ROW = defineString('TOP_ROW', { default: 'hung=500/10/20/100,sold=50/10/3' }); // when the top row turns into "Most hung" and "Top sellers" (rows.js)
const PHONE_LOGS_PER_DAY = defineInt('PHONE_LOGS_PER_DAY', { default: 300 }); // debug builds only

const base = () => `https://${REGION}-${process.env.GCLOUD_PROJECT}.cloudfunctions.net/api`;

let art = null; // one for each running copy, so its list is kept between requests
const getArt = () => (art ??= createArt({ db: getFirestore(), bucket: getStorage().bucket(), FieldValue, limits: { liked: LIKED_PER_PERSON.value() }, points: () => pointsFrom(TOP_ROW.value()) }));

function parts() {
  const mode = modeOf(SELLING.value(), STRIPE_KEY.value(), PRINTER.value());
  if (!mode.on) return { mode };
  const stripe = new Stripe(STRIPE_KEY.value(), { maxNetworkRetries: 2, timeout: 20_000 });
  const printer = PRINTER.value() === 'lumaprints'
    ? lumaprints({ key: LUMAPRINTS_KEY.value(), secret: LUMAPRINTS_SECRET.value(), store: LUMAPRINTS_STORE.value(), codes: codesFrom(PRINT_CODES.value()), live: mode.live })
    : pretend();
  const prices = pricesFrom(PRICES.value());
  const bucket = getStorage().bucket();
  const orders = createOrders({
    db: getFirestore(), bucket, stripe, printer, art: getArt(), live: mode.live, prices, FieldValue,
    tax: SALES_TAX.value() === 'on',
    limits: { orders: { person: ORDERS_PER_PERSON.value(), everyone: ORDERS_PER_DAY.value() } },
    urls: {
      paid: `${base()}/paid`,
      back: `${base()}/back`,
      // The printer fetches the photo itself. The link works for a week and for this one file.
      photo: async (path) => (await bucket.file(path).getSignedUrl({ version: 'v4', action: 'read', expires: Date.now() + 7 * 24 * 3600_000 }))[0],
    },
  });
  return { mode, prices, stripe, orders };
}

export const api = onRequest(
  { region: REGION, secrets: SECRETS, memory: '1GiB', timeoutSeconds: 120, maxInstances: 5, concurrency: 4, invoker: 'public' },
  traced('api', createApi({
    parts, art: getArt,
    verifyUser: async (token) => (await getAuth().verifyIdToken(token)).uid,
    verifyApp: async (token) => { await getAppCheck().verifyToken(token); },
    requireApp: () => REQUIRE_APP_CHECK.value() !== 'false',
    stripeSecret: () => STRIPE_WEBHOOK_SECRET.value(),
    countPhoneLog: async () => {
      const day = new Date().toISOString().slice(0, 10);
      const ref = getFirestore().doc(`usage/logs_${day}`);
      return getFirestore().runTransaction(async (t) => {
        const used = (await t.get(ref)).get('count') ?? 0;
        if (used >= PHONE_LOGS_PER_DAY.value()) return false;
        t.set(ref, { count: used + 1, until: new Date(Date.now() + 3 * 24 * 3600_000) });
        return true;
      });
    },
  })),
);

export const sweep = onSchedule(
  { region: REGION, schedule: 'every 60 minutes', secrets: SECRETS, memory: '512MiB', timeoutSeconds: 300, maxInstances: 1, retryCount: 0 },
  async () => {
    try {
      const { mode, orders } = parts();
      if (mode.on) await orders.sweep();
    } catch (error) {
      log.error('sweep failed', why(error));
      throw error;
    }
  },
);

// Photo looks: people's own photos made into art. Their functions need two more keys, and a deploy
// fails while a key is missing, so this line stays off until both are set (README, "Photo looks").
// export * from './looks-index.js';
