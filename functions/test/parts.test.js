import { test } from 'node:test';
import assert from 'node:assert/strict';
import { modeOf } from '../mode.js';
import { SIZES, FRAMES, productCode, sizeOf, frameOf, pricesFrom, publicCatalog } from '../catalog.js';
import { gelatoOrder, gelato, readUpdate, signedByGelato, splitLines, splitName, PrintRefused } from '../printer.js';
import { clean, scrub } from '../log.js';

test('test money never prints, and live money never goes missing', () => {
  assert.deepEqual(modeOf('off', undefined, 'pretend'), { on: false, live: false });
  assert.deepEqual(modeOf('test', 'sk_test_x', 'pretend'), { on: true, live: false });
  assert.deepEqual(modeOf('test', 'rk_test_x', 'gelato'), { on: true, live: false });
  assert.deepEqual(modeOf('live', 'sk_live_x', 'gelato'), { on: true, live: true });
  for (const [selling, key, printer] of [['test', 'sk_live_x', 'gelato'], ['live', 'sk_test_x', 'gelato'], ['live', 'sk_live_x', 'pretend'], ['test', '', 'gelato'], ['test', undefined, 'gelato'], ['on', 'sk_test_x', 'gelato']]) {
    assert.throws(() => modeOf(selling, key, printer), (e) => e.status === 500 && !e.message.includes('Stripe'));
  }
});

test('the codes match the ones on gelato.com', () => {
  assert.equal(productCode(sizeOf('11x14'), frameOf('wood'), true), 'framed_poster_mounted_premium_270x350-mm-11x14-inch_natural-wood_wood_w20xt20-mm_plexiglass_270x350-mm-11x14-inch_200-gsm-80lb-coated-silk_4-0_hor');
  assert.equal(productCode(sizeOf('24x36'), frameOf('white'), false), 'framed_poster_mounted_premium_600x900-mm-24x36-inch_white_wood_w20xt20-mm_plexiglass_600x900-mm-24x36-inch_200-gsm-80lb-coated-silk_4-0_ver');
  const all = SIZES.flatMap((s) => FRAMES.flatMap((f) => [productCode(s, f, true), productCode(s, f, false)]));
  assert.equal(new Set(all).size, 36);
});

const order = { id: 'ABCDEFGHJK', uid: 'ann', code: 'c', photoUrl: 'https://f.test/a', name: 'Ann Bee', email: 'a@b.co', address: { line1: '1 Main St', city: 'Neptune', state: 'NJ', postal_code: '07753', country: 'US' } };

test('Gelato is always told draft or order, never left to guess', () => {
  assert.equal(gelatoOrder({ ...order, live: false }).orderType, 'draft');
  assert.equal(gelatoOrder({ ...order }).orderType, 'draft');
  assert.equal(gelatoOrder({ ...order, live: true }).orderType, 'order');
});

test("names and addresses fit Gelato's limits, and nothing is dropped in silence", () => {
  assert.deepEqual(splitName('Mary Jane van der Berg'), { firstName: 'Mary Jane van der', lastName: 'Berg' });
  assert.deepEqual(splitName('Cher'), { firstName: 'Cher', lastName: '-' });
  assert.equal(splitName('x'.repeat(60)).firstName.length, 25);
  assert.deepEqual(splitLines('1 Main St', 'Apt 4'), { addressLine1: '1 Main St', addressLine2: 'Apt 4' });
  assert.deepEqual(splitLines('12345 North Something Boulevard Northwest', 'Apt 4'), { addressLine1: '12345 North Something Boulevard', addressLine2: 'Northwest, Apt 4' });
  assert.throws(() => splitLines('1 Main St', 'y'.repeat(36)), PrintRefused);
});

test('what Gelato answers is read right', async () => {
  const answer = (status, body) => async () => new Response(JSON.stringify(body), { status });
  let asked;
  const ok = gelato({ key: 'k', live: false, call: async (url, init) => { asked = { url, init }; return new Response('{"id":"g1"}'); } });
  assert.equal(await ok.create(order), 'g1');
  assert.equal(asked.url, 'https://order.gelatoapis.com/v4/orders');
  assert.equal(JSON.parse(asked.init.body).orderType, 'draft');
  await assert.rejects(gelato({ key: 'k', call: answer(400, { message: 'state' }) }).create(order), PrintRefused);
  for (const status of [401, 429, 500, 503]) await assert.rejects(gelato({ key: 'k', call: answer(status, {}) }).create(order), (e) => !(e instanceof PrintRefused));
  const search = gelato({ key: 'k', call: answer(200, { orders: [{ id: 'x', orderReferenceId: 'OTHER', fulfillmentStatus: 'draft' }, { id: 'dead', orderReferenceId: order.id, fulfillmentStatus: 'canceled' }, { id: 'g7', orderReferenceId: order.id, fulfillmentStatus: 'draft' }] }) });
  assert.equal(await search.find(order.id), 'g7');
});

test('only https tracking links reach the phone', () => {
  const from = (trackingUrl) => readUpdate({ fulfillmentStatus: 'shipped', shipment: { packages: [{ trackingUrl }] } });
  assert.deepEqual(from('https://t.test/1'), { status: 'shipped', said: 'shipped', tracking: 'https://t.test/1' });
  for (const bad of ['javascript:alert(1)', 'http://t.test', 'https://t.test/"><script>', 5, null]) assert.equal(from(bad).tracking, null);
  assert.equal(readUpdate({ fulfillmentStatus: 'something new' }).status, null);
  assert.equal(readUpdate(null).status, null);
});

test('an unsigned update, or one with no secret set, is refused', () => {
  const body = Buffer.from('{}');
  assert.equal(signedByGelato(body, 'sha256=', 'x'), false);
  assert.equal(signedByGelato(body, undefined, 'x'), false);
  assert.equal(signedByGelato(body, 'sha256=whatever', ''), false);
});

test('keys, tokens and pictures are cleaned out of every line', () => {
  const dirty = 'sk_live_abcdefgh1234 whsec_abcdefgh1234 Bearer abcdefghijklmnopqrstuvwxyz eyJhbGciOi.eyJzdWIi.sig a@b.co data:image/jpeg;base64,AAAA cs_test_a1b2c3d4e5f6g7 https://f.test/x?X-Goog-Signature=abc';
  const got = clean(dirty);
  for (const bit of ['abcdefgh1234', 'eyJ', 'a@b.co', 'AAAA', 'Signature=abc', 'a1b2c3d4e5']) assert.ok(!got.includes(bit), bit);
  const deep = scrub({ to: { name: 'Ann', address: { line1: '1 Main', city: 'Neptune', postal_code: '07753' } }, email: 'x', photo: 'zzz' });
  assert.ok(!/Ann|Main|Neptune|07753|zzz/.test(JSON.stringify(deep)));
});

test('prices are read exactly, or not at all', () => {
  assert.deepEqual([...pricesFrom(' 8x10=1000, 24x36=20000 ')], [['8x10', 1000], ['24x36', 20000]]);
  assert.equal(pricesFrom('').size, 0);
  for (const bad of ['8x10=10', '8x10=9.99', '9x9=1000', '8x10=1000,8x10=2000', '8x10', '8x10=-1000']) assert.throws(() => pricesFrom(bad), /PRICES/);
  assert.deepEqual(publicCatalog(pricesFrom('12x16=2000')).sizes, [{ id: '12x16', width: 12, height: 16, price: 2000 }]);
});
