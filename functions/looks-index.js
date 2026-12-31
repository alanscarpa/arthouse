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
import { fal, unnamed } from './look-fal.js';
import { pretend } from './look-maker.js';
import { deviceMarks } from './device.js';
import { HttpError } from './errors.js';
import { log, traced, why } from './log.js';

const REGION = 'us-central1';
const SELLING = defineString('SELLING', { default: 'off' }); // the same settings as in index.js
const REQUIRE_APP_CHECK = defineString('REQUIRE_APP_CHECK', { default: 'true' });
const FAL_KEY = defineSecret('FAL_KEY');
const DEVICE_KEY = defineSecret('DEVICE_KEY'); // Apple's DeviceCheck key, the text of the .p8 file
const LOOKS = defineString('LOOKS', { default: 'off' }); // off, pretend (free, for debugging) or fal
const LOOK_MODEL = defineString('LOOK_MODEL', { default: 'blackforestlabs/flux-3/klein/edit-image' }); // fal's name of the model that makes them
const LOOK_MODEL_MORE = defineString('LOOK_MODEL_MORE', { default: '{}' }); // settings that go along, as JSON: {"num_inference_steps":40}
const LOOK_KIDS_MODEL = defineString('LOOK_KIDS_MODEL', { default: 'fal-ai/qwen-image-edit-2511' }); // and for photos with kids: the terms of the other one's maker forbid those
const LOOK_KIDS_MODEL_MORE = defineString('LOOK_KIDS_MODEL_MORE', { default: '{}' });
const LOOK_CHECK_MODEL = defineString('LOOK_CHECK_MODEL', { default: '' }); // look-fal.js says what these do. fal retired the one we had, so this has to be picked
const LOOK_SECOND_MODEL = defineString('LOOK_SECOND_MODEL', { default: 'nvidia/nemotron-3-nano-omni/vision' });
const LOOK_YOUNG_MODEL = defineString('LOOK_YOUNG_MODEL', { default: 'fal-ai/moondream3-preview/query' });
const LOOK_COUNT_MODEL = defineString('LOOK_COUNT_MODEL', { default: 'fal-ai/moondream3-preview/detect' });
const LOOK_KIDS = defineString('LOOK_KIDS', { default: 'no' }); // ready: photos with kids too, when the menu has `guardian`
const LOOKS_FREE = defineInt('LOOKS_FREE', { default: 3 });
const LOOKS_PER_ORDER = defineInt('LOOKS_PER_ORDER', { default: 10 });
const LOOKS_PER_DAY = defineInt('LOOKS_PER_DAY', { default: 100 }); // everyone together: this is the spending cap
const LOOK_ASKS_PER_PERSON = defineInt('LOOK_ASKS_PER_PERSON', { default: 20 }); // a day, whatever comes of it
const LOOK_REFUSALS_PER_PERSON = defineInt('LOOK_REFUSALS_PER_PERSON', { default: 6 });
const LOOK_TESTERS = defineString('LOOK_TESTERS', { default: '' }); // IDs of our own guest accounts, with commas. They run past their tries, never with SELLING=live
const DEVICE_KEY_ID = defineString('DEVICE_KEY_ID', { default: '' }); // empty: free tries follow the guest account only
const APPLE_TEAM = defineString('APPLE_TEAM', { default: '98E8SVTQ29' });

let looksOnce = null;
function getLooks() {
  if (looksOnce) return looksOnce;
  const which = LOOKS.value();
  if (!['off', 'pretend', 'fal'].includes(which)) throw new HttpError(500, 'Something went wrong on our side', { detail: `LOOKS is "${which}"` });
  if (which === 'fal' && ![LOOK_MODEL, LOOK_KIDS_MODEL, LOOK_CHECK_MODEL, LOOK_SECOND_MODEL, LOOK_YOUNG_MODEL, LOOK_COUNT_MODEL].every((m) => m.value())) throw new HttpError(500, 'Something went wrong on our side', { detail: 'one of the LOOK_ models is empty' });
  if (which === 'fal' && LOOK_CHECK_MODEL.value() === LOOK_SECOND_MODEL.value()) throw new HttpError(500, 'Something went wrong on our side', { detail: 'the two checkers have to be different models' });
  const live = SELLING.value() === 'live';
  if (live && which === 'pretend') throw new HttpError(500, 'Something went wrong on our side', { detail: 'LOOKS is pretend while SELLING is live' });
  const maker = which === 'fal'
    ? fal({
      key: FAL_KEY.value().trim(), imageModel: LOOK_MODEL.value(), more: JSON.parse(LOOK_MODEL_MORE.value()),
      kidsModel: LOOK_KIDS_MODEL.value(), kidsMore: JSON.parse(LOOK_KIDS_MODEL_MORE.value()),
      checkModel: LOOK_CHECK_MODEL.value(), secondModel: LOOK_SECOND_MODEL.value(), youngModel: LOOK_YOUNG_MODEL.value(), countModel: LOOK_COUNT_MODEL.value(),
      log: (fields) => log.info('fal answered', fields),
    })
    : pretend();
  // fal's terms: everyone who uses an app built on it is 18. So no looks without that question.
  const stored = menuFrom(getFirestore());
  const read = async () => {
    const menu = await stored();
    if (menu && which === 'fal' && !menu.adult) throw new HttpError(500, 'Something went wrong on our side', { detail: 'the menu has no `adult`, and fal needs it' });
    const missing = menu && which === 'fal' ? unnamed(menu.agree.text, [LOOK_MODEL.value(), LOOK_KIDS_MODEL.value()]) : [];
    if (missing.length) throw new HttpError(500, 'Something went wrong on our side', { detail: `the text people say yes to doesn't name ${missing.join(' and ')}` });
    return menu;
  };
  looksOnce = createLooks({
    db: getFirestore(), bucket: getStorage().bucket(), FieldValue, maker, live,
    menu: async () => (which === 'off' ? null : read()),
    checks: createChecks({ ask: maker.ask, moderate: maker.moderate, young: maker.young, count: maker.count, kids: () => LOOK_KIDS.value() }),
    limits: { free: LOOKS_FREE.value(), perOrder: LOOKS_PER_ORDER.value(), perDay: LOOKS_PER_DAY.value(), asksPerPerson: LOOK_ASKS_PER_PERSON.value(), refusalsPerPerson: LOOK_REFUSALS_PER_PERSON.value() },
    testers: LOOK_TESTERS.value().split(',').map((id) => id.trim()).filter(Boolean),
    device: DEVICE_KEY_ID.value() ? deviceMarks({ key: DEVICE_KEY.value(), keyId: DEVICE_KEY_ID.value(), team: APPLE_TEAM.value(), live: true }) : null,
  });
  return looksOnce;
}

export const looks = onRequest(
  { region: REGION, secrets: [FAL_KEY, DEVICE_KEY], memory: '1GiB', timeoutSeconds: 300, maxInstances: 3, concurrency: 4, invoker: 'public' },
  traced('looks', createLooksApi({
    looks: getLooks,
    link: (file) => `https://firebasestorage.googleapis.com/v0/b/${getStorage().bucket().name}/o/${encodeURIComponent(`look-menu/${file}`)}?alt=media`,
    verifyUser: async (token) => (await getAuth().verifyIdToken(token)).uid,
    verifyApp: async (token) => { await getAppCheck().verifyToken(token); },
    requireApp: () => REQUIRE_APP_CHECK.value() !== 'false',
  })),
);

export const looksSweep = onSchedule(
  { region: REGION, schedule: 'every 60 minutes', secrets: [FAL_KEY, DEVICE_KEY], memory: '512MiB', timeoutSeconds: 300, maxInstances: 1, retryCount: 0 },
  async () => {
    try { await getLooks().sweep(); } catch (error) { log.error('looks sweep failed', why(error)); throw error; }
  },
);
