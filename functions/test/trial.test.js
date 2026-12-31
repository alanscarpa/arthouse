// The photo looks trial: the money that runs out, files in the database, and fal, with stand-ins for fal.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import sharp from 'sharp';
import { FieldValue, getFirestore } from 'firebase-admin/firestore';
import { getApp } from 'firebase-admin/app';
import { jpeg, lines, person, refused } from './help.js';
import { createPurse } from '../purse.js';
import { chunks } from '../chunks.js';
import { fal, sideBySide, unnamed } from '../look-fal.js';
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
    key: 'SECRET', imageModel: 'm/edit', more: { quality: 'high' }, checkModel: 'c', prices: PRICES,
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
  assert.deepEqual([body.image_size, body.sync_mode, body.num_images, body.quality], [{ width: 1200, height: 1600 }, true, 1, 'high']);
  assert.equal(body.image_urls[0], `data:image/jpeg;base64,${Buffer.from('PHOTO').toString('base64')}`);
  assert.equal(said.prompt, '{"words":"say \\"hi\\""}');
  for (const q of QUESTIONS.words) assert.ok(said.system_prompt.includes(q));
});

test('fal: a no from its filter is a friendly no; anything odd is a failure', async () => {
  const make = (reply) => fal({ key: 'k', imageModel: 'm', more: { quality: 'high' }, checkModel: 'c', prices: PRICES, pay: async () => {}, fetch: async () => reply });
  const paint = (reply) => make(reply).paint({ photo: Buffer.from('x'), prompt: 'p', width: 1200, height: 1600 });
  await assert.rejects(paint(answer({ detail: [{ type: 'content_policy_violation', msg: 'no' }] }, 422)), (e) => e instanceof Refused);
  await assert.rejects(paint(answer({ detail: [{ type: 'no_media_generated', msg: 'no' }] }, 422)), (e) => e instanceof Refused);
  await assert.rejects(paint(answer({ detail: 'Exhausted balance' }, 403)), refused(502));
  await assert.rejects(paint(answer({ images: [{ url: 'https://elsewhere.test/a.png' }] })), refused(502));
  await assert.rejects(make(answer({ output: 'I would rather not' })).ask('before', 'Q', { pictures: [Buffer.from('x')] }), refused(502));
});

test('fal: every model gets the photo under its own name, with its own settings', async () => {
  for (const [imageModel, name] of [['openai/gpt-image-2.5/sunburst/edit', 'image_urls'], ['fal-ai/qwen-image-edit-2511', 'image_urls'], ['blackforestlabs/flux-3/klein/edit-image', 'image_urls'], ['fal-ai/hidream-o1-image/edit', 'reference_image_urls'], ['fal-ai/flux-2/klein/4b/base/edit', 'image_urls']]) {
    let sent;
    const maker = fal({ key: 'k', imageModel, more: { num_inference_steps: 40 }, checkModel: 'c', fetch: async (url, { body }) => { sent = [url, JSON.parse(body)]; return answer({ images: [{ url: 'data:image/png;base64,UE5H' }] }); } });
    await maker.paint({ photo: Buffer.from('x'), prompt: 'P', width: 1200, height: 1600 });
    assert.equal(sent[0], `https://fal.run/${imageModel}`);
    assert.ok(sent[1][name][0].startsWith('data:image/jpeg'));
    assert.deepEqual([sent[1].num_inference_steps, 'quality' in sent[1]], [40, false]);
  }
});

test('fal: a photo with a kid goes to its own model, never to the other one', async () => {
  const calls = []; const paid = [];
  const set = { key: 'k', imageModel: 'blackforestlabs/flux-3/klein/edit-image', checkModel: 'c', prices: { ...PRICES, kids: 9 }, pay: async (cents) => { paid.push(cents); }, fetch: async (url, { body }) => { calls.push([url, JSON.parse(body)]); return answer({ images: [{ url: 'data:image/png;base64,UE5H' }] }); } };
  const want = { photo: Buffer.from('x'), prompt: 'P', avoid: 'text', width: 1200, height: 1600 };
  const maker = fal({ ...set, kidsModel: 'fal-ai/qwen-image-edit-2511' });
  await maker.paint(want); await maker.paint({ ...want, kids: true });
  assert.deepEqual(calls.map(([url]) => url), ['https://fal.run/blackforestlabs/flux-3/klein/edit-image', 'https://fal.run/fal-ai/qwen-image-edit-2511']);
  assert.deepEqual([calls[0][1].enable_prompt_expansion, 'negative_prompt' in calls[0][1], calls[1][1].negative_prompt, 'enable_prompt_expansion' in calls[1][1]], [false, false, 'text', false]);
  assert.deepEqual(paid, [8, 9]);
  await assert.rejects(fal(set).paint({ ...want, kids: true }), refused(502));
  for (const kidsModel of [set.imageModel, 'blackforestlabs/flux-3/pro/edit-image', 'fal-ai/flux-3/edit']) {
    await assert.rejects(fal({ ...set, kidsModel }).paint({ ...want, kids: true }), refused(502), 'not even when the settings say so');
  }
  assert.equal(calls.length, 2);
  await fal({ ...set, kidsModel: 'fal-ai/hunyuan-image/v3/instruct/edit' }).paint({ ...want, kids: true });
  assert.deepEqual([calls[2][1].enable_prompt_expansion, calls[2][1].image_urls.length], [false, 1]);
  const google = fal({ ...set, kidsModel: 'fal-ai/nano-banana-2/edit' });
  await google.paint({ ...want, kids: true }); await google.paint({ ...want, width: 1600, height: 1200, kids: true });
  const [, sent] = calls[3];
  assert.deepEqual([sent.aspect_ratio, calls[4][1].aspect_ratio, sent.resolution, sent.enable_web_search, sent.enable_image_search, 'image_size' in sent, sent.sync_mode], ['3:4', '4:3', '2K', false, false, false, true]);
});

test('fal: describes a photo with the checker, and a broken answer never shows in the error', async () => {
  let said = '{"people":[],"animals":["dog"]}'; let sent;
  const maker = fal({ key: 'k', imageModel: 'm', checkModel: 'nvidia/one/vision', fetch: async (url, { body }) => { sent = JSON.parse(body); return answer({ output: said }); } });
  assert.deepEqual(await maker.describe('WHO?', Buffer.from('x')), { people: [], animals: ['dog'] });
  assert.match(sent.system_prompt, /^WHO\?\n\nAnswer with one JSON object and nothing else: \{"people"/);
  said = '{"people": ginger}';
  await assert.rejects(maker.describe('WHO?', Buffer.from('x')), (e) => e.status === 502 && !`${e.detail} ${e.cause?.message} ${e.stack}`.includes('ginger'));
});

test('fal: the black picture its filter hands back counts as a no', async () => {
  const maker = fal({ key: 'k', imageModel: 'm', checkModel: 'c', fetch: async () => answer({ images: [{ url: 'data:image/png;base64,UE5H' }], has_nsfw_concepts: [true] }) });
  await assert.rejects(maker.paint({ photo: Buffer.from('x'), prompt: 'p', width: 1, height: 1 }), (e) => e instanceof Refused);
});

test('fal: the checks without OpenAI: its own model, two pictures as one, and two second opinions', async () => {
  const calls = []; const paid = []; let age = 'No.'; let bare = 0.0002;
  const maker = fal({
    key: 'k', imageModel: 'm', checkModel: 'nvidia/one/vision', secondModel: 'nvidia/two/vision', youngModel: 'fal-ai/eyes/query', prices: PRICES, pay: async (cents) => { paid.push(cents); },
    fetch: async (url, { body }) => {
      calls.push([url.replace('https://fal.run/', ''), JSON.parse(body)]);
      if (url.endsWith('nsfw')) return answer({ nsfw_probability: bare });
      if (url.endsWith('query')) return answer({ output: age });
      return answer({ output: JSON.stringify({ ...none('words'), undress: true, notALook: true }) });
    },
  });
  const photo = await jpeg(900, 1200); const made = await jpeg(1200, 1600);
  await maker.ask('after', 'Q', { pictures: [photo, made] });
  const [path, body] = calls[0];
  assert.equal(path, 'nvidia/one/vision');
  assert.match(body.system_prompt, /^The first picture is on the left/);
  const { width, height } = await sharp(Buffer.from(body.image_url.split(',')[1], 'base64')).metadata();
  assert.deepEqual([width, height], [768 * 2 + 24, 1024]);
  assert.equal((await sharp(await sideBySide([photo])).metadata()).width, 768);
  assert.deepEqual(await maker.moderate({ text: 'x', question: 'Q' }), ['undress']);
  assert.equal(calls[1][0], 'nvidia/two/vision');
  assert.deepEqual(await maker.moderate({ picture: photo }), []);
  for (bare of [0.1, 0.67, 1]) assert.deepEqual(await maker.moderate({ picture: photo }), ['nudity']);
  for (bare of [null, undefined, '0', true, -1, 2]) await assert.rejects(maker.moderate({ picture: photo }), refused(502), String(bare));
  for (const [said, young] of [['No.', false], ['no', false], ['No, everyone is an adult.', false], ['Yes', true], ['Not sure', true], ['No way to tell', true], ['Nobody knows', true]]) {
    age = said;
    assert.equal(await maker.young('Q', photo), young, said);
  }
  age = '';
  await assert.rejects(maker.young('Q', photo), refused(502));
  assert.equal(paid.length, calls.length, 'every call is paid for first');
  assert.ok(!calls.some(([p]) => /openai|openrouter/.test(p)));
});

test('the whole trial: a picture is made and paid for, a kid is refused before it costs a picture, then the money ends', async () => {
  const base = fresh(); let kid = false; let painted = 0;
  const maker = fal({
    key: 'k', imageModel: 'm/edit', more: { quality: 'high' }, checkModel: 'c', prices: PRICES, pay: createPurse({ db: base, most: 21 }),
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

test('the whole trial with kids on: no parent’s OK, no picture; with it the photo never goes to FLUX.3', async () => {
  const base = fresh(); const calls = []; let age = 'No'; let seen = {}; let sees = 'woman';
  const maker = fal({
    key: 'k', imageModel: 'blackforestlabs/flux-3/klein/edit-image', kidsModel: 'fal-ai/qwen-image-edit-2511', checkModel: 'nvidia/one/vision', secondModel: 'nvidia/one/vision', youngModel: 'fal-ai/eyes/query',
    prices: { ...PRICES, kids: 9 }, pay: createPurse({ db: base, most: 500 }),
    fetch: async (url, { body }) => {
      const model = url.replace('https://fal.run/', ''); const want = JSON.parse(body);
      calls.push(model);
      if (model.endsWith('nsfw')) return answer({ nsfw_probability: 0 });
      if (model.endsWith('query')) return answer({ output: age });
      if (model.startsWith('nvidia')) {
        const said = want.system_prompt.includes('WHO?') ? { people: [{ is: sees, hair: 'short black', skin: 'fair', glasses: false, beard: 'none', clothes: 'red shirt' }], animals: [] }
          : want.system_prompt.includes('maybeUnder18') ? { ...none('before'), person: true, ...seen } : none('afterKids');
        return answer({ output: JSON.stringify(said) });
      }
      const { bytes } = await pretend().paint({ photo: Buffer.from(want.image_urls[0].split(',')[1], 'base64'), ...want.image_size });
      return answer({ images: [{ url: `data:image/png;base64,${bytes.toString('base64')}` }] });
    },
  });
  const menu = checkMenu({
    always: 'A', blocked: [], kidsAlways: 'K', looks: [{ id: 'loud', name: 'Loud', line: 'l', kids: true, prompt: { pets: '{who}', people: '{who}', kids: '{who}' } }, { id: 'ink', name: 'Ink', line: 'l', prompt: 'I' }],
    ask: { words: 'w', before: 'b', after: 'a', who: 'WHO?', age: 'g', kids: 'k', kidsDressed: 'd' }, agree: { version: 'v1', company: 'fal', text: 't' }, adult: { version: 'a1', text: 't' }, guardian: { version: 'g1', text: 't' },
  });
  const looks = createLooks({
    db: base, bucket: chunks(base), FieldValue, maker, live: false, menu: async () => menu,
    checks: createChecks({ ask: maker.ask, moderate: maker.moderate, young: maker.young, kids: () => 'ready' }),
    limits: { free: 50, perOrder: 0, perDay: 50, asksPerPerson: 80, refusalsPerPerson: 25 },
  });
  const ann = person(); const photo = await jpeg(900, 1200);
  const go = async (more = {}) => { calls.length = 0; const { id } = await looks.ask(ann, { look: 'loud', agreed: 'v1', adult: 'a1', ...more }); return looks.make(ann, id, photo); };
  const drew = () => calls.filter((m) => /flux|qwen/.test(m));
  const asks = (e) => e.status === 422 && e.reason === 'refused-kidsAsk';

  // Any one of the three that look at age is enough, and then nothing is drawn by anyone.
  seen = { maybeUnder18: true }; await assert.rejects(go(), asks); assert.deepEqual(drew(), []);
  seen = {}; age = 'Yes'; await assert.rejects(go(), asks); assert.deepEqual(drew(), []);
  age = 'No'; sees = 'girl'; await assert.rejects(go(), asks); assert.deepEqual(drew(), []);
  for (const guardian of ['g0', true, '']) await assert.rejects(go({ guardian }), refused(428));
  assert.deepEqual(calls, [], 'the wrong yes stops before a photo is sent');

  await go({ guardian: 'g1' });
  assert.deepEqual(drew(), ['fal-ai/qwen-image-edit-2511']);
  sees = 'woman'; await go({ guardian: 'g1' });
  assert.deepEqual(drew(), ['fal-ai/qwen-image-edit-2511'], 'also when every check sees only grown-ups');
  await go();
  assert.deepEqual(drew(), ['blackforestlabs/flux-3/klein/edit-image'], 'grown-ups only');
});

test('the text people say yes to has to name everyone who gets the photo', () => {
  const text = 'fal draws it, OpenAI and Thorn help look for abuse.';
  assert.deepEqual(unnamed(text, ['blackforestlabs/flux-3/klein/edit-image', 'fal-ai/qwen-image-edit-2511', null]), []);
  assert.deepEqual(unnamed(text, ['m', 'fal-ai/nano-banana-2/edit']), ['Google']);
  assert.deepEqual(unnamed('fal draws it.', ['m']), ['OpenAI', 'Thorn']);
});

test('fal: people are counted by the boxes around them, the same box twice is one, and an odd answer is a failure', async () => {
  const box = (x, more = {}) => ({ x_min: x, y_min: 0.1, x_max: x + 0.1, y_max: 0.9, ...more }); const calls = []; const paid = []; let objects;
  const maker = fal({ key: 'k', imageModel: 'm', checkModel: 'c', countModel: 'fal-ai/eyes/detect', prices: PRICES, pay: async (cents) => { paid.push(cents); }, fetch: async (url, { body }) => { calls.push([url, JSON.parse(body)]); return answer({ objects }); } });
  for (const [found, n] of [[[], 0], [[box(0.1)], 1], [[box(0.1), box(0.11), box(0.5)], 2], [[box(0.1), box(0.17)], 2]]) { objects = found; assert.equal(await maker.count('person', Buffer.from('x')), n); }
  assert.deepEqual([calls[0][0], calls[0][1].prompt, calls[0][1].preview, paid.length], ['https://fal.run/fal-ai/eyes/detect', 'person', false, 4]);
  for (const odd of [undefined, null, 'one', [{}], [box(0.1, { x_max: '1' })]]) { objects = odd; await assert.rejects(maker.count('person', Buffer.from('x')), refused(502)); }
  assert.equal(fal({ key: 'k', imageModel: 'm', checkModel: 'c' }).count, null);
});
