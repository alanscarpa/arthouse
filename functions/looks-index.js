// The functions for photo looks (looks.js), apart from the shop: only these two can use the maker's key.
// index.js switches them on.

import { onRequest } from 'firebase-functions/v2/https';
import { onSchedule } from 'firebase-functions/v2/scheduler';
import { defineSecret, defineString, defineInt } from 'firebase-functions/params';
import { getAuth } from 'firebase-admin/auth';
import { getAppCheck } from 'firebase-admin/app-check';
import { getFirestore, FieldValue } from 'firebase-admin/firestore';
import { getStorage } from 'firebase-admin/storage';
import { createLooks } from './looks.js';
import { createLooksApi } from './looks-api.js';
import { menuFrom } from './look-menu.js';
import { createChecks } from './look-check.js';
import { openai, pretend } from './look-maker.js';
import { deviceMarks } from './device.js';
import { HttpError } from './errors.js';
import { log, traced, why } from './log.js';

const REGION = 'us-central1';
const SELLING = defineString('SELLING', { default: 'off' }); // the same settings as in index.js
const REQUIRE_APP_CHECK = defineString('REQUIRE_APP_CHECK', { default: 'true' });
const OPENAI_KEY = defineSecret('OPENAI_KEY');
const DEVICE_KEY = defineSecret('DEVICE_KEY'); // Apple's DeviceCheck key, the text of the .p8 file
const LOOKS = defineString('LOOKS', { default: 'off' }); // off, pretend (free, for debugging) or openai
const LOOK_MODEL = defineString('LOOK_MODEL', { default: '' }); // which model makes them, and how finely
const LOOK_QUALITY = defineString('LOOK_QUALITY', { default: 'medium' });
const LOOK_CHECK_MODEL = defineString('LOOK_CHECK_MODEL', { default: '' });
const LOOK_KIDS = defineString('LOOK_KIDS', { default: 'no' }); // ready: ready looks only, once the maker keeps no photos
const LOOKS_FREE = defineInt('LOOKS_FREE', { default: 3 });
const LOOKS_PER_ORDER = defineInt('LOOKS_PER_ORDER', { default: 10 });
const LOOKS_PER_DAY = defineInt('LOOKS_PER_DAY', { default: 100 }); // everyone together: this is the spending cap
const LOOK_ASKS_PER_PERSON = defineInt('LOOK_ASKS_PER_PERSON', { default: 20 }); // a day, whatever comes of it
const LOOK_REFUSALS_PER_PERSON = defineInt('LOOK_REFUSALS_PER_PERSON', { default: 6 });
const DEVICE_KEY_ID = defineString('DEVICE_KEY_ID', { default: '' }); // empty: free tries follow the guest account only
const APPLE_TEAM = defineString('APPLE_TEAM', { default: '98E8SVTQ29' });

let looksOnce = null;
function getLooks() {
  if (looksOnce) return looksOnce;
  const which = LOOKS.value();
  if (!['off', 'pretend', 'openai'].includes(which)) throw new HttpError(500, 'Something went wrong on our side', { detail: `LOOKS is "${which}"` });
  if (which === 'openai' && !(LOOK_MODEL.value() && LOOK_CHECK_MODEL.value())) throw new HttpError(500, 'Something went wrong on our side', { detail: 'LOOK_MODEL or LOOK_CHECK_MODEL is empty' });
  const live = SELLING.value() === 'live';
  if (live && which === 'pretend') throw new HttpError(500, 'Something went wrong on our side', { detail: 'LOOKS is pretend while SELLING is live' });
  const maker = which === 'openai'
    ? openai({ key: OPENAI_KEY.value(), imageModel: LOOK_MODEL.value(), quality: LOOK_QUALITY.value(), checkModel: LOOK_CHECK_MODEL.value() })
    : pretend();
  const read = menuFrom(getFirestore());
  looksOnce = createLooks({
    db: getFirestore(), bucket: getStorage().bucket(), FieldValue, maker, live,
    menu: async () => (which === 'off' ? null : read()),
    checks: createChecks({ ask: maker.ask, moderate: maker.moderate, kids: () => LOOK_KIDS.value() }),
    limits: { free: LOOKS_FREE.value(), perOrder: LOOKS_PER_ORDER.value(), perDay: LOOKS_PER_DAY.value(), asksPerPerson: LOOK_ASKS_PER_PERSON.value(), refusalsPerPerson: LOOK_REFUSALS_PER_PERSON.value() },
    device: DEVICE_KEY_ID.value() ? deviceMarks({ key: DEVICE_KEY.value(), keyId: DEVICE_KEY_ID.value(), team: APPLE_TEAM.value(), live: true }) : null,
  });
  return looksOnce;
}

export const looks = onRequest(
  { region: REGION, secrets: [OPENAI_KEY, DEVICE_KEY], memory: '1GiB', timeoutSeconds: 240, maxInstances: 3, concurrency: 4, invoker: 'public' },
  traced('looks', createLooksApi({
    looks: getLooks,
    link: (file) => `https://firebasestorage.googleapis.com/v0/b/${getStorage().bucket().name}/o/${encodeURIComponent(`look-menu/${file}`)}?alt=media`,
    verifyUser: async (token) => (await getAuth().verifyIdToken(token)).uid,
    verifyApp: async (token) => { await getAppCheck().verifyToken(token); },
    requireApp: () => REQUIRE_APP_CHECK.value() !== 'false',
  })),
);

export const looksSweep = onSchedule(
  { region: REGION, schedule: 'every 60 minutes', secrets: [OPENAI_KEY, DEVICE_KEY], memory: '512MiB', timeoutSeconds: 300, maxInstances: 1, retryCount: 0 },
  async () => {
    try { await getLooks().sweep(); } catch (error) { log.error('looks sweep failed', why(error)); throw error; }
  },
);
