// Arthouse's server: takes an order for a framed print, opens Stripe's payment page, and hands the
// paid order to the printer. Previews never touch it; only an order sends a photo off the phone.
//
// Every address the phone calls needs a Firebase sign-in token (a silent guest account) and an App
// Check token from the real app. The two webhooks need Stripe's or Gelato's signature instead.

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
import { gelato, pretend } from './printer.js';
import { modeOf } from './mode.js';
import { pricesFrom } from './catalog.js';
import { log, traced, why } from './log.js';

initializeApp();

const REGION = 'us-central1';
const STRIPE_KEY = defineSecret('STRIPE_KEY');
const STRIPE_WEBHOOK_SECRET = defineSecret('STRIPE_WEBHOOK_SECRET');
const GELATO_KEY = defineSecret('GELATO_KEY');
const GELATO_WEBHOOK_SECRET = defineSecret('GELATO_WEBHOOK_SECRET');
const SECRETS = [STRIPE_KEY, STRIPE_WEBHOOK_SECRET, GELATO_KEY, GELATO_WEBHOOK_SECRET];

const SELLING = defineString('SELLING', { default: 'off' }); // off, test or live (mode.js)
const PRINTER = defineString('PRINTER', { default: 'pretend' }); // pretend or gelato
const PRICES = defineString('PRICES', { default: '' }); // cents, with shipping (catalog.js, pricesFrom)
const SALES_TAX = defineString('SALES_TAX', { default: 'off' }); // on: Stripe Tax adds it at checkout
const REQUIRE_APP_CHECK = defineString('REQUIRE_APP_CHECK', { default: 'true' });
const ORDERS_PER_PERSON = defineInt('ORDERS_PER_PERSON', { default: 10 }); // a day, paid or not
const ORDERS_PER_DAY = defineInt('ORDERS_PER_DAY', { default: 200 }); // everyone together
const PHONE_LOGS_PER_DAY = defineInt('PHONE_LOGS_PER_DAY', { default: 300 }); // debug builds only

const base = () => `https://${REGION}-${process.env.GCLOUD_PROJECT}.cloudfunctions.net/api`;

function parts() {
  const mode = modeOf(SELLING.value(), STRIPE_KEY.value(), PRINTER.value());
  if (!mode.on) return { mode };
  const stripe = new Stripe(STRIPE_KEY.value(), { maxNetworkRetries: 2, timeout: 20_000 });
  const printer = PRINTER.value() === 'gelato' ? gelato({ key: GELATO_KEY.value(), live: mode.live }) : pretend();
  const prices = pricesFrom(PRICES.value());
  const bucket = getStorage().bucket();
  const orders = createOrders({
    db: getFirestore(), bucket, stripe, printer, live: mode.live, prices, FieldValue,
    tax: SALES_TAX.value() === 'on',
    limits: { orders: { person: ORDERS_PER_PERSON.value(), everyone: ORDERS_PER_DAY.value() } },
    urls: {
      paid: `${base()}/paid`,
      back: `${base()}/back`,
      // Gelato fetches the photo itself. The link works for a week and for this one file.
      photo: async (path) => (await bucket.file(path).getSignedUrl({ version: 'v4', action: 'read', expires: Date.now() + 7 * 24 * 3600_000 }))[0],
    },
  });
  return { mode, prices, stripe, orders };
}

export const api = onRequest(
  { region: REGION, secrets: SECRETS, memory: '1GiB', timeoutSeconds: 120, maxInstances: 5, concurrency: 4, invoker: 'public' },
  traced('api', createApi({
    parts, log,
    verifyUser: async (token) => (await getAuth().verifyIdToken(token)).uid,
    verifyApp: async (token) => { await getAppCheck().verifyToken(token); },
    requireApp: () => REQUIRE_APP_CHECK.value() !== 'false',
    stripeSecret: () => STRIPE_WEBHOOK_SECRET.value(),
    gelatoSecret: () => GELATO_WEBHOOK_SECRET.value(),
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
