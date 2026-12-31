// Photo looks for one phone, before there is an account with the maker (README, "Try the looks on
// one phone"). Goes online by itself: no shop, no orders, no printer, and none of their keys. It has
// a database of its own, so nothing the old app uses is touched.
//
// tools/trial.js puts this together with the menu, which is not in this repo.

import { readFileSync } from 'node:fs';
import { onRequest } from 'firebase-functions/v2/https';
import { onSchedule } from 'firebase-functions/v2/scheduler';
import { defineSecret } from 'firebase-functions/params';
import { getApp, initializeApp } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { getAppCheck } from 'firebase-admin/app-check';
import { getFirestore, FieldValue } from 'firebase-admin/firestore';
import { createLooks } from './looks.js';
import { createLooksApi } from './looks-api.js';
import { checkMenu } from './look-menu.js';
import { createChecks } from './look-check.js';
import { createPurse } from './purse.js';
import { chunks } from './chunks.js';
import { fal } from './look-fal.js';
import { log, traced, why } from './log.js';

initializeApp();
const REGION = 'us-central1';
const FAL_KEY = defineSecret('FAL_KEY');

const SAMPLES = /^\/samples\/([a-z0-9-]{1,60}\.jpg)$/;

const here = (path) => new URL(`./trial/${path}`, import.meta.url);
let kept = null;
// What the trial started with.
const OLD = { image: 'openai/gpt-image-2.5/sunburst/edit', more: { quality: 'high' }, check: 'openai/gpt-6-luna' };
// Comes with the menu: the most that may ever be spent, all of it together, what each call takes
// out of it, which models run (look-fal.js), and whether the questions about age and kids are on. Fixed when the trial is put together, so changing it takes another deploy.
const money = () => JSON.parse(readFileSync(here('trial.json'), 'utf8'));
const menu = () => (kept ??= checkMenu(JSON.parse(readFileSync(here('menu.json'), 'utf8'))));

let once = null;
function getLooks() {
  if (once) return once;
  const db = getFirestore(getApp(), 'looks');
  const { mostCents, prices, models = OLD, kids, testers } = money();
  const maker = fal({
    key: FAL_KEY.value().trim(), imageModel: models.image, more: models.more, kidsModel: models.kids, kidsMore: models.kidsMore, checkModel: models.check, secondModel: models.second, youngModel: models.young, countModel: models.count,
    pay: createPurse({ db, most: mostCents }), prices, log: (fields) => log.info('fal answered', fields),
  });
  once = createLooks({
    db, bucket: chunks(db), FieldValue, maker, live: false, device: null, testers, menu: async () => menu(),
    checks: createChecks({ ask: maker.ask, moderate: maker.moderate, young: maker.young, count: maker.count, kids: () => (kids === true ? 'ready' : 'no') }),
    limits: { free: 50, perOrder: 0, perDay: 50, asksPerPerson: 80, refusalsPerPerson: 25 },
  });
  return once;
}

const api = createLooksApi({
  looks: getLooks,
  link: (file) => `https://${REGION}-${process.env.GCLOUD_PROJECT}.cloudfunctions.net/looks/samples/${file}`,
  verifyUser: async (token) => (await getAuth().verifyIdToken(token)).uid,
  verifyApp: async (token) => { await getAppCheck().verifyToken(token); },
  requireApp: () => true, // only a phone whose debug token is registered gets in
});

export const looks = onRequest(
  { region: REGION, secrets: [FAL_KEY], memory: '1GiB', timeoutSeconds: 300, maxInstances: 1, concurrency: 4, invoker: 'public' },
  traced('looks', async (req, res) => {
    // Our own sample pictures, the ones that are in the app too. Open to anyone.
    const [, file] = (req.method === 'GET' && SAMPLES.exec(req.path)) || [];
    if (!file) return api(req, res);
    const known = [...menu().looks.map((l) => l.picture), ...menu().cards.flatMap((c) => [c.before, c.after])];
    if (!known.includes(file)) return res.status(404).json({ error: 'There is nothing here.' });
    res.set('Content-Type', 'image/jpeg').set('Cache-Control', 'public, max-age=3600').set('X-Content-Type-Options', 'nosniff');
    return res.status(200).send(readFileSync(here(file)));
  }),
);

export const looksSweep = onSchedule(
  { region: REGION, schedule: 'every 60 minutes', secrets: [FAL_KEY], memory: '512MiB', timeoutSeconds: 300, maxInstances: 1, retryCount: 0 },
  async () => {
    try { await getLooks().sweep(); } catch (error) { log.error('looks sweep failed', why(error)); throw error; }
  },
);
