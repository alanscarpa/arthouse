// The photo looks on one phone, through fal (README, "Try the looks on one phone").
//
//   node functions/tools/trial.js build <menu folder>
//       Puts the trial together in .looks-trial/ (never committed). The folder holds menu.json and
//       trial.json (the most that may be spent, and what each call takes out of it).
//   APP_CHECK_TOKEN=... node functions/tools/trial.js try <project> <photo.jpg> <look> <out.jpg>
//       Makes one real picture the way the phone does, so it costs money. The token is the phone's
//       App Check debug token; it is never printed.

import { cp, mkdir, readFile, writeFile } from 'node:fs/promises';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { checkMenu } from '../look-menu.js';

const functions = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const repo = resolve(functions, '..');
const out = join(repo, '.looks-trial');
const samples = join(repo, 'v2/Arthouse/Samples');

// What someone says yes to in the trial: the photo takes another road than it will at launch.
const AGREE = {
  version: '2026-12-30-trial', company: 'fal and OpenAI',
  text: 'This is a test on your own phone. To make this, we send your photo, and anything you type, to fal, which passes it to OpenAI to draw and to OpenRouter and OpenAI to check. We take the location out first and ask fal not to keep it. OpenAI may hold it for up to 30 days to check for abuse. We don’t keep your photo, and we delete the finished picture from our server after a day. Adults and pets only, and only people who are fine with it.',
};
const CARDS = [
  { look: 'royal', headline: 'Always knew it.', button: 'Use my pic', before: 'sample-dog-a.jpg', after: 'sample-dog-b.jpg' },
  { look: 'loud-pop', headline: 'Still judging you.', button: 'Use my pic', before: 'sample-cat-a.jpg', after: 'sample-cat-b.jpg' },
  { look: 'anime', headline: 'Main characters.', button: 'Use my pic', before: 'sample-pals-a.jpg', after: 'sample-pals-b.jpg' },
];

async function build(folder) {
  if (!folder) throw new Error('Which folder is the menu in?');
  const raw = JSON.parse(await readFile(join(folder, 'menu.json'), 'utf8'));
  const menu = { ...raw, agree: AGREE, cards: CARDS, looks: raw.looks.map((l) => ({ ...l, picture: `sample-look-${l.id}.jpg` })) };
  checkMenu(menu);
  const money = JSON.parse(await readFile(join(folder, 'trial.json'), 'utf8'));
  const cents = (n) => Number.isInteger(n) && n > 0;
  if (!cents(money.mostCents) || money.mostCents > 500 || !cents(money.prices?.paint) || !cents(money.prices?.ask)) throw new Error('trial.json needs mostCents, up to 500, and prices for paint and ask, in cents');
  await mkdir(join(out, 'trial'), { recursive: true });
  for (const file of ['chunks', 'errors', 'log', 'look-check', 'look-fal', 'look-menu', 'looks', 'looks-api', 'looks-trial', 'orders', 'person', 'purse', 'photo', 'printer', 'catalog', 'art', 'rows', 'mode']) await cp(join(functions, `${file}.js`), join(out, `${file}.js`));
  const pack = JSON.parse(await readFile(join(functions, 'package.json'), 'utf8'));
  await writeFile(join(out, 'package.json'), JSON.stringify({ ...pack, main: 'looks-trial.js', scripts: {} }, null, 2));
  await cp(join(functions, 'package-lock.json'), join(out, 'package-lock.json'));
  await writeFile(join(out, 'trial/menu.json'), JSON.stringify(menu));
  await writeFile(join(out, 'trial/trial.json'), JSON.stringify(money));
  for (const file of new Set([...menu.looks.map((l) => l.picture), ...CARDS.flatMap((c) => [c.before, c.after])])) await cp(join(samples, file), join(out, 'trial', file));
  console.log(`Ready in .looks-trial: ${menu.looks.length} looks${menu.words ? ' and their own words' : ''}, ${CARDS.length} cards, at most $${(money.mostCents / 100).toFixed(2)} in all.`);
}

async function ask(url, options, what) {
  const response = await fetch(url, { ...options, signal: AbortSignal.timeout(250_000) });
  if (response.headers.get('content-type')?.startsWith('image/')) return Buffer.from(await response.arrayBuffer());
  const answer = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(`${what}: ${response.status} ${answer.error?.message ?? answer.error ?? ''}`);
  return answer;
}

async function tryOne(project, photo, look, file) {
  if (!file) throw new Error('Use: trial.js try <project> <photo.jpg> <look> <out.jpg>');
  const token = process.env.APP_CHECK_TOKEN?.trim();
  if (!token) throw new Error('Set APP_CHECK_TOKEN first.');
  const plist = await readFile(join(repo, 'ArtHouse/GoogleService-Info.plist'), 'utf8');
  const of = (name) => new RegExp(`<key>${name}</key>\\s*<string>([^<]+)</string>`).exec(plist)?.[1];
  if (of('PROJECT_ID') !== project) throw new Error(`The app belongs to ${of('PROJECT_ID')}, not ${project}`);
  const google = { 'Content-Type': 'application/json', 'X-Goog-Api-Key': of('API_KEY'), 'X-Ios-Bundle-Identifier': of('BUNDLE_ID') };
  const post = (body) => ({ method: 'POST', headers: google, body: JSON.stringify(body) });
  const app = await ask(`https://firebaseappcheck.googleapis.com/v1/projects/${project}/apps/${of('GOOGLE_APP_ID')}:exchangeDebugToken`, post({ debugToken: token }), 'App Check');
  const guest = await ask('https://identitytoolkit.googleapis.com/v1/accounts:signUp', post({ returnSecureToken: true }), 'guest account');
  try {
    const base = `https://us-central1-${project}.cloudfunctions.net/looks/v1/looks`;
    const headers = { Authorization: `Bearer ${guest.idToken}`, 'X-Firebase-AppCheck': app.token };
    const menu = await ask(base, { headers }, 'menu');
    console.log(`On: ${menu.on}. Looks: ${menu.looks.map((l) => l.id).join(', ')}.`);
    const began = Date.now();
    const { id } = await ask(base, { method: 'POST', headers: { ...headers, 'Content-Type': 'application/json' }, body: JSON.stringify({ look, agreed: menu.agree.version }) }, 'asking');
    await ask(`${base}/${id}/photo`, { method: 'PUT', headers: { ...headers, 'Content-Type': 'image/jpeg' }, body: await readFile(photo) }, 'making');
    await writeFile(file, await ask(`${base}/${id}/picture`, { headers }, 'picture'));
    await ask(`${base}/${id}`, { method: 'DELETE', headers }, 'deleting');
    console.log(`Made in ${Math.round((Date.now() - began) / 1000)} seconds: ${file}`);
  } finally {
    await ask('https://identitytoolkit.googleapis.com/v1/accounts:delete', post({ idToken: guest.idToken }), 'guest account').catch((e) => console.error(e.message));
  }
}

const [what, ...rest] = process.argv.slice(2);
try {
  if (what === 'build') await build(...rest);
  else if (what === 'try') await tryOne(...rest);
  else throw new Error('Use: trial.js build <menu folder>, or trial.js try <project> <photo.jpg> <look> <out.jpg>');
} catch (error) {
  console.error(error.message);
  process.exit(1);
}
