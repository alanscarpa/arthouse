// The photo looks trial: the money that runs out, files in the database, and fal, with stand-ins for fal.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { FieldValue, getFirestore } from 'firebase-admin/firestore';
import { getApp } from 'firebase-admin/app';
import { jpeg, lines, person, refused } from './help.js';
import { createPurse } from '../purse.js';
import { chunks } from '../chunks.js';
import { fal } from '../look-fal.js';
import { createLooks } from '../looks.js';
import { createChecks, QUESTIONS, Refused } from '../look-check.js';
import { checkMenu } from '../look-menu.js';
import { pretend } from '../look-maker.js';

const PRICES = { paint: 8, ask: 1 };
// A database of its own for each test, as the trial has, so each starts with nothing spent.
let many = 0;
const fresh = () => getFirestore(getApp(), `trial-${process.pid}-${many += 1}`);
const answer = (body, status = 200) => ({ ok: status < 400, status, headers: new Headers({ 'x-fal-billable-units': '1' }), json: async () => body });
const none = (kind) => Object.fromEntries(QUESTIONS[kind].map((q) => [q, false]));

test('the money runs out and stays out, also for calls at the same time', async () => {
  const base = fresh();
  const pay = createPurse({ db: base, most: 30 });
  const all = await Promise.allSettled(Array.from({ length: 8 }, () => pay(8, 'paint')));
  assert.equal(all.filter((r) => r.status === 'fulfilled').length, 3);
  assert.equal((await base.doc('spent/looks').get()).get('cents'), 24);
  await pay(6, 'the rest');
  await assert.rejects(createPurse({ db: base, most: 30 })(1, 'ask'), refused(503), 'a new copy of the server remembers');
  assert.ok(lines.some((l) => l.includes('looks-cap')));
});

test('a count that can’t be read, or a missing price, stops the call', async () => {
  const base = fresh();
  await base.doc('spent/looks').set({ cents: 'many' });
  await assert.rejects(createPurse({ db: base, most: 30 })(1, 'ask'));
  for (const price of [0, -1, 1.5, undefined, NaN]) await assert.rejects(createPurse({ db: fresh(), most: 30 })(price, 'x'));
  for (const most of [undefined, NaN, -5]) assert.throws(() => createPurse({ db: base, most }));
});

test('a file comes back from the database just as it was, and is gone after', async () => {
  const bucket = chunks(fresh());
  const file = bucket.file('looks/ABC/made.jpg');
  const big = randomBytes(2_500_001); const small = randomBytes(10);
  await file.save(big);
  assert.ok((await file.download())[0].equals(big));
  await file.save(small);
  assert.ok((await file.download())[0].equals(small), 'a smaller one leaves nothing of the bigger');
  await file.delete({ ignoreNotFound: true });
  await assert.rejects(file.download());
  await file.delete({ ignoreNotFound: true });
  await assert.rejects(file.save(Buffer.alloc(9_000_000)));
});

test('fal: pays first, asks it to keep nothing, and sends the photo inside the request', async () => {
  const calls = []; const paid = [];
  const maker = fal({
    key: 'SECRET', imageModel: 'm/edit', quality: 'high', checkModel: 'c', prices: PRICES,
    pay: async (cents) => { paid.push(cents); },
    fetch: async (url, options) => {
      assert.equal(paid.length, calls.length + 1, 'paid before the call');
      calls.push([url, options, JSON.parse(options.body)]);
      return url.includes('router') ? answer({ output: 'Sure:\n```json\n{"sexual": true}\n```', usage: {} }) : answer({ images: [{ url: `data:image/png;base64,${Buffer.from('PNG').toString('base64')}` }] });
    },
  });
  const { bytes } = await maker.paint({ photo: Buffer.from('PHOTO'), prompt: 'P', width: 1200, height: 1600, uid: 'u' });
  assert.equal(bytes.toString(), 'PNG');
  assert.deepEqual(await maker.ask('words', 'Q', { text: 'say "hi"' }), { sexual: true });
  assert.deepEqual(paid, [8, 1]);
  const [[url, options, body], [, , said]] = calls;
  assert.equal(url, 'https://fal.run/m/edit');
  assert.equal(options.headers.Authorization, 'Key SECRET');
  assert.equal(options.headers['X-Fal-Store-IO'], '0');
  assert.equal(options.headers['X-Fal-No-Retry'], '1');
  assert.deepEqual([body.image_size, body.sync_mode, body.num_images], [{ width: 1200, height: 1600 }, true, 1]);
  assert.equal(body.image_urls[0], `data:image/jpeg;base64,${Buffer.from('PHOTO').toString('base64')}`);
  assert.equal(said.prompt, '{"words":"say \\"hi\\""}');
  for (const q of QUESTIONS.words) assert.ok(said.system_prompt.includes(q));
});

test('fal: a no from its filter is a friendly no; anything odd is a failure', async () => {
  const make = (reply) => fal({ key: 'k', imageModel: 'm', quality: 'high', checkModel: 'c', prices: PRICES, pay: async () => {}, fetch: async () => reply });
  const paint = (reply) => make(reply).paint({ photo: Buffer.from('x'), prompt: 'p', width: 1200, height: 1600 });
  await assert.rejects(paint(answer({ detail: [{ type: 'content_policy_violation', msg: 'no' }] }, 422)), (e) => e instanceof Refused);
  await assert.rejects(paint(answer({ detail: 'Exhausted balance' }, 403)), refused(502));
  await assert.rejects(paint(answer({ images: [{ url: 'https://elsewhere.test/a.png' }] })), refused(502));
  await assert.rejects(make(answer({ output: 'I would rather not' })).ask('before', 'Q', { pictures: [Buffer.from('x')] }), refused(502));
});

test('the whole trial: a picture is made and paid for, a kid is refused before it costs a picture, then the money ends', async () => {
  const base = fresh(); let kid = false; let painted = 0;
  const maker = fal({
    key: 'k', imageModel: 'm/edit', quality: 'high', checkModel: 'c', prices: PRICES, pay: createPurse({ db: base, most: 21 }),
    fetch: async (url, { body }) => {
      const want = JSON.parse(body);
      if (url.includes('router')) return answer({ output: JSON.stringify(want.image_urls.length === 1 ? { ...none('before'), maybeUnder18: kid } : none('after')) });
      painted += 1;
      const { bytes } = await pretend().paint({ photo: Buffer.from(want.image_urls[0].split(',')[1], 'base64'), ...want.image_size });
      return answer({ images: [{ url: `data:image/png;base64,${bytes.toString('base64')}` }] });
    },
  });
  const menu = checkMenu({ always: 'A', blocked: [], looks: [{ id: 'loud', name: 'Loud', line: 'l', prompt: 'L' }], ask: { words: 'w', before: 'b', after: 'a' }, agree: { version: 'v1', company: 'fal', text: 't' } });
  const looks = createLooks({
    db: base, bucket: chunks(base), FieldValue, maker, live: false, menu: async () => menu,
    checks: createChecks({ ask: maker.ask, moderate: maker.moderate, kids: () => 'no' }),
    limits: { free: 50, perOrder: 0, perDay: 50, asksPerPerson: 80, refusalsPerPerson: 25 },
  });
  const ann = person(); const photo = await jpeg(900, 1200);
  const go = async () => { const { id } = await looks.ask(ann, { look: 'loud', agreed: 'v1' }); return looks.make(ann, id, photo); };
  const cents = async () => (await base.doc('spent/looks').get()).get('cents');
  const { id, left } = await go();
  assert.equal(left, 49);
  assert.ok((await looks.picture(ann, id)).length > 1000);
  assert.equal(await cents(), 10);
  kid = true;
  await assert.rejects(go(), refused(422));
  assert.deepEqual([painted, await cents()], [1, 11]);
  kid = false;
  await go();
  assert.equal(await cents(), 21);
  await assert.rejects(go(), refused(503));
  assert.equal(painted, 2);
  assert.equal(await cents(), 21);
  await looks.remove(ann, id);
  await assert.rejects(looks.picture(ann, id), refused(404));
});
