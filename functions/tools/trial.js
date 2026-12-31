// The photo looks on one phone, through fal (README, "Try the looks on one phone").
//
//   node functions/tools/trial.js build <menu folder>
//       Puts the trial together in .looks-trial/ (never committed). The folder holds menu.json, the .jpg samples it names, and
//       trial.json: mostCents and prices (paint, ask, and if wanted kids and count), and if wanted `models` (image, more, kids, kidsMore, check, second, young, count) and
//       `adult: true` and `kids: true`, which switch on the questions about age and about kids, and `testers`, our own
//       guest accounts that may run past their tries. The money in all stays the limit for them too.
//   APP_CHECK_TOKEN=... node functions/tools/trial.js try <project> <photo.jpg> <look> <out.jpg> [kids]
//       Makes one real picture the way the phone does, so it costs money. Running it says you are 18. `kids` takes the
//       road for photos with kids; try that with a picture of grown-ups. The token is the phone's
//       App Check debug token; it is never printed.

import { cp, mkdir, readdir, readFile, writeFile } from 'node:fs/promises';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { checkMenu } from '../look-menu.js';
import { isGoogle, unnamed } from '../look-fal.js';

const functions = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const repo = resolve(functions, '..');
const out = join(repo, '.looks-trial');

// What someone says yes to in the trial: the photo takes another road than it will at launch.
const AGREE = {
  version: '2026-12-30-trial', company: 'fal and OpenAI',
  text: 'This is a test on your own phone. To make this, we send your photo, and anything you type, to fal, which passes it to OpenAI to draw and to OpenRouter and OpenAI to check. We take the location out first and ask fal not to keep it. OpenAI may hold it for up to 30 days to check for abuse. We don’t keep your photo, and we delete the finished picture from our server after a day. Adults and pets only, and only people who are fine with it.',
};

// The same without OpenAI in it.
const AGREE_FAL = {
  version: '2026-12-30-fal-3', company: 'fal',
  text: 'This is a test on your own phone. To make this, we send your photo, and anything you type, to fal, which runs the AI that draws it and checks it. fal may send it to OpenAI to look for abuse, and compares it with known abuse pictures, with a tool by Thorn. We take the location out first and ask fal not to keep it. We don’t keep your photo, and we delete the finished picture from our server within a day, or within two hours if there are kids in it. Only use a photo if the people in it are fine with that.',
};
const AGREE_GOOGLE = { version: '2026-12-30-google', company: 'fal and Google', text: AGREE_FAL.text.replace(' We take', ' If there are kids in it, fal passes it to Google, whose AI draws it. We take') };
// A model by OpenAI or Google, or one behind the router, means the photo goes further than fal.
const agreeWith = ({ kids, ...others }) => {
  const further = (m) => typeof m === 'string' && (isGoogle(m) || !/^(nvidia|fal-ai|blackforestlabs)\//.test(m));
  const names = [...Object.values(others).filter(further), ...(further(kids) && !isGoogle(kids) ? [kids] : [])];
  if (!names.length) return isGoogle(kids) ? AGREE_GOOGLE : AGREE_FAL;
  if (names.every((m) => m.startsWith('openai/')) && !isGoogle(kids)) return AGREE;
  throw new Error(`Nobody has been told where a photo goes with ${names.join(', ')}: write that text first`);
};

async function build(folder) {
  if (!folder) throw new Error('Which folder is the menu in?');
  const raw = JSON.parse(await readFile(join(folder, 'menu.json'), 'utf8'));
  const there = await readdir(folder);
  const money = JSON.parse(await readFile(join(folder, 'trial.json'), 'utf8'));
  // Off unless trial.json says otherwise: without these in the menu nobody is asked, and photos with kids are refused.
  // Words need two different checkers. With only one there are the ready looks and nothing to type.
  const words = money.models && money.models.second === money.models.check ? null : raw.words;
  const menu = { ...raw, words, agree: money.models ? agreeWith(money.models) : AGREE, adult: money.adult === true ? raw.adult : null, guardian: money.kids === true ? raw.guardian : null, looks: raw.looks.map((l) => ({ ...l, picture: there.includes(l.picture) ? l.picture : null })) };
  checkMenu(menu);
  if (money.kids === true && !(money.adult === true && menu.guardian && menu.adult && money.models?.young && money.models?.kids)) throw new Error('kids: true needs adult: true, both texts in the menu, and the models `young` and `kids`');
  if (/^blackforestlabs\/|flux-3/i.test(money.models?.kids ?? '')) throw new Error('models.kids: the maker of FLUX.3 forbids photos of anyone under 18');
  if (money.models && !money.models.image?.startsWith('openai/')) {
    const missing = unnamed(menu.agree.text, [money.models.image, money.models.kids]);
    if (missing.length) throw new Error(`The text people say yes to doesn't name ${missing.join(' and ')}`);
  }
  if (isGoogle(money.models?.kids) && !(money.prices?.kids >= 13)) throw new Error('prices.kids: Google\'s model costs 12 cents a picture, so count 13 or more');
  if (money.models && !money.models.count) throw new Error('models.count is missing: without it nobody counts the people in a picture');
  const cents = (n) => Number.isInteger(n) && n > 0;
  if (!cents(money.mostCents) || money.mostCents > 1000 || !cents(money.prices?.paint) || !cents(money.prices?.ask)) throw new Error('trial.json needs mostCents, up to 1000, and prices for paint and ask, in cents');
  if (money.testers !== undefined && !(Array.isArray(money.testers) && money.testers.length <= 5 && money.testers.every((id) => /^[A-Za-z0-9]{20,40}$/.test(id)))) throw new Error('trial.json: testers is a list of up to 5 guest account IDs');
  await mkdir(join(out, 'trial'), { recursive: true });
  for (const file of ['chunks', 'errors', 'log', 'look-check', 'look-fal', 'look-menu', 'look-who', 'looks', 'looks-api', 'looks-trial', 'orders', 'person', 'purse', 'photo', 'printer', 'catalog', 'art', 'rows', 'mode']) await cp(join(functions, `${file}.js`), join(out, `${file}.js`));
  const pack = JSON.parse(await readFile(join(functions, 'package.json'), 'utf8'));
  await writeFile(join(out, 'package.json'), JSON.stringify({ ...pack, main: 'looks-trial.js', scripts: {} }, null, 2));
  await cp(join(functions, 'package-lock.json'), join(out, 'package-lock.json'));
  await writeFile(join(out, 'trial/menu.json'), JSON.stringify(menu));
  await writeFile(join(out, 'trial/trial.json'), JSON.stringify(money));
  for (const file of new Set([...menu.looks.map((l) => l.picture), ...menu.cards.flatMap((c) => [c.before, c.after])].filter(Boolean))) await cp(join(folder, file), join(out, 'trial', file));
  console.log(`Ready in .looks-trial: ${menu.looks.length} looks${menu.words ? ' and their own words' : ''}, ${menu.cards.length} cards, ${menu.looks.filter((l) => l.picture).length} samples, at most $${(money.mostCents / 100).toFixed(2)} in all.`);
}

async function ask(url, options, what) {
  const response = await fetch(url, { ...options, signal: AbortSignal.timeout(250_000) });
  if (response.headers.get('content-type')?.startsWith('image/')) return Buffer.from(await response.arrayBuffer());
  const answer = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(`${what}: ${response.status} ${answer.error?.message ?? answer.error ?? ''}`);
  return answer;
}

async function tryOne(project, photo, look, file, kids) {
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
    const { id } = await ask(base, { method: 'POST', headers: { ...headers, 'Content-Type': 'application/json' }, body: JSON.stringify({ look, agreed: menu.agree.version, ...(menu.adult ? { adult: menu.adult.version } : {}), ...(kids === 'kids' ? { guardian: menu.guardian?.version ?? 'off' } : {}) }) }, 'asking');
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
