import { test } from 'node:test';
import assert from 'node:assert/strict';
import { modeOf } from '../mode.js';
import { productOf, pricesFrom, pricesOf, publicCatalog, title } from '../catalog.js';
import { lumaprints, codesFrom, CODE_KEYS, splitLines, splitName, trackingLink, PrintRefused } from '../printer.js';
import { clean, scrub } from '../log.js';

test('test money never prints, and live money never goes missing', () => {
  assert.deepEqual(modeOf('off', undefined, 'pretend'), { on: false, live: false });
  assert.deepEqual(modeOf('test', 'sk_test_x', 'pretend'), { on: true, live: false });
  assert.deepEqual(modeOf('test', 'rk_test_x', 'lumaprints'), { on: true, live: false });
  assert.deepEqual(modeOf('live', 'sk_live_x', 'lumaprints'), { on: true, live: true });
  for (const [selling, key, printer] of [['test', 'sk_live_x', 'lumaprints'], ['live', 'sk_test_x', 'lumaprints'], ['live', 'sk_live_x', 'pretend'], ['test', '', 'lumaprints'], ['test', undefined, 'lumaprints'], ['on', 'sk_test_x', 'lumaprints'], ['test', 'sk_test_x', 'lumaprint']]) {
    assert.throws(() => modeOf(selling, key, printer), (e) => e.status === 500 && !e.message.includes('Stripe'));
  }
});

const codes = codesFrom('poster=103001,canvas=101001/2,framed-black=105001/7+9');
const item = { kind: 'framed', size: '12x16', frame: 'black', landscape: true, photoUrl: 'https://f.test/a' };
const order = { id: 'ABCDEFGHJK', name: 'Ann Bee', items: [item, { kind: 'poster', size: '18x24', frame: null, landscape: false, photoUrl: 'https://f.test/b' }], address: { line1: '1 Main St', line2: null, city: 'Neptune', state: 'NJ', postal_code: '07753', country: 'US' } };

/** A pretend Lumaprints: answers by path, and remembers what it was asked. */
function press(answers, options = {}) {
  const asked = [];
  const call = async (url, init) => {
    const path = new URL(url).pathname.replace('/api/v1', '');
    asked.push({ url, path, body: init.body ? JSON.parse(init.body) : null, init });
    const answer = answers[`${init.method} ${path}`] ?? { status: 404, body: { message: 'Not found' } };
    return new Response(JSON.stringify(answer.body), { status: answer.status ?? 200 });
  };
  return { asked, printer: lumaprints({ key: 'k', secret: 's', store: 818, codes, live: false, call, ...options }) };
}

test('test orders go to the sandbox, and only live ones to the real printer', async () => {
  const answers = { 'POST /orders': { status: 201, body: { orderNumber: 10000001440 } } };
  const sandbox = press(answers);
  assert.equal(await sandbox.printer.create(order), '10000001440');
  assert.ok(sandbox.asked.every((a) => a.url.startsWith('https://us.api-sandbox.lumaprints.com/')));
  const missing = press(answers, { live: undefined });
  await missing.printer.create(order);
  assert.ok(missing.asked.every((a) => a.url.includes('sandbox')), 'when in doubt, the sandbox');
  const real = press(answers, { live: true });
  await real.printer.create(order);
  assert.ok(real.asked.every((a) => a.url.startsWith('https://us.api.lumaprints.com/')));
});

test('an order says exactly what to print, and takes the cheapest shipping', async () => {
  const { asked, printer } = press({
    'POST /pricing/shipping': { body: { shippingMethods: [{ method: 'ground', cost: 22.43 }, { method: 'freight', cost: 0 }, { method: 'usps_ground_advantage', cost: 12.48 }] } },
    'POST /orders': { status: 201, body: { orderNumber: 7 } },
  });
  await printer.create(order);
  const { body, init } = asked.at(-1);
  assert.equal(init.headers.Authorization, `Basic ${Buffer.from('k:s').toString('base64')}`);
  assert.deepEqual(body, {
    externalId: 'ABCDEFGHJK', storeId: 818, shippingMethod: 'usps_ground_advantage', productionTime: 'regular',
    recipient: { firstName: 'Ann', lastName: 'Bee', addressLine1: '1 Main St', addressLine2: '', city: 'Neptune', state: 'NJ', zipCode: '07753', country: 'US' },
    orderItems: [
      { externalItemId: 'ABCDEFGHJK-0', subcategoryId: 105001, quantity: 1, width: 16, height: 12, orderItemOptions: [7, 9], file: { imageUrl: 'https://f.test/a' } },
      { externalItemId: 'ABCDEFGHJK-1', subcategoryId: 103001, quantity: 1, width: 18, height: 24, file: { imageUrl: 'https://f.test/b' } },
    ],
  });
  const noQuote = press({ 'POST /pricing/shipping': { status: 500, body: {} }, 'POST /orders': { status: 201, body: { orderNumber: 7 } } });
  await noQuote.printer.create(order);
  assert.equal(noQuote.asked.at(-1).body.shippingMethod, 'default');
});

test('a refusal is told apart from trouble that passes', async () => {
  const with_ = (status, body) => press({ 'POST /orders': { status, body } }).printer.create(order);
  await assert.rejects(with_(400, { message: 'Invalid state' }), PrintRefused);
  await assert.rejects(with_(406, { message: 'Image sized incorrectly' }), PrintRefused);
  for (const [status, body] of [[401, {}], [429, {}], [500, {}], [400, { message: 'externalId already exists' }], [400, { message: 'Default billing address not set' }]]) {
    await assert.rejects(with_(status, body), (e) => !(e instanceof PrintRefused));
  }
  await assert.rejects(press({}).printer.create({ ...order, items: [{ ...item, photoUrl: `https://f.test/${'x'.repeat(1100)}` }] }), /longer/);
  await assert.rejects(press({}).printer.create({ ...order, items: [{ ...item, frame: 'oak' }] }), PrintRefused);
});

test('an order that arrived without an answer is found again', async () => {
  const page = (orders, totalPages = 1) => ({ body: { orders, totalPages } });
  const find = (answer) => press({ 'GET /orders': answer }).printer.find(order.id);
  assert.equal(await find(page([{ externalId: 'OTHER', orderNumber: '1' }, { externalId: order.id, orderNumber: '10000000794', orderStatus: 'Awaiting Fulfillment' }])), '10000000794');
  assert.equal(await find(page([{ externalId: order.id, orderNumber: '1', orderStatus: 'Canceled' }])), null);
  assert.equal(await find({ status: 404, body: {} }), null);
  await assert.rejects(find({ status: 500, body: {} }));
});

test('where an order is, and a link to follow it', async () => {
  const get = (orderStatus, shipments) => press({ 'GET /orders/7': { body: { orderStatus } }, 'GET /shipments/7': { body: { shipments } } }).printer.get('7');
  assert.deepEqual(await get('Awaiting Fulfillment'), { status: 'printing', said: 'Awaiting Fulfillment', tracking: null, unpaid: false });
  assert.equal((await get('awaiting_fulfillment')).status, 'printing');
  assert.equal((await get('Pending Payment')).unpaid, true);
  assert.equal((await get('Canceled')).status, 'problem');
  assert.equal((await get('Something new')).status, null);
  assert.deepEqual(await get('Shipped', [{ carrier: 'FedEx', trackingNumber: '392964503590' }]), { status: 'shipped', said: 'Shipped', tracking: 'https://www.fedex.com/fedextrack/?trknbr=392964503590', unpaid: false });
  assert.match(trackingLink('USPS', '9400100000000000000000'), /^https:\/\/tools\.usps\.com\//);
  assert.match(trackingLink('UPS', '1Z999AA10123456784'), /^https:\/\/www\.ups\.com\//);
  for (const [carrier, number] of [['Pigeon', '123456'], ['USPS', '1"><script>'], ['USPS', null], [null, '123456']]) assert.equal(trackingLink(carrier, number), null);
});

test('names and addresses fit a label, and nothing is dropped in silence', () => {
  assert.deepEqual(splitName('Mary Jane van der Berg'), { firstName: 'Mary Jane van der', lastName: 'Berg' });
  assert.deepEqual(splitName('Cher'), { firstName: 'Cher', lastName: '-' });
  assert.deepEqual(splitName(''), { firstName: '-', lastName: '-' });
  assert.deepEqual(splitLines('1 Main St', 'Apt 4'), { addressLine1: '1 Main St', addressLine2: 'Apt 4' });
  assert.deepEqual(splitLines('12345 North Something Boulevard Northwest', 'Apt 4'), { addressLine1: '12345 North Something Boulevard', addressLine2: 'Northwest, Apt 4' });
  assert.throws(() => splitLines('1 Main St', 'y'.repeat(36)), PrintRefused);
});

test('keys, tokens and pictures are cleaned out of every line', () => {
  const dirty = 'sk_live_abcdefgh1234 whsec_abcdefgh1234 Bearer abcdefghijklmnopqrstuvwxyz Basic YWJjZGVmZ2hpamtsbW5vcA== eyJhbGciOi.eyJzdWIi.sig a@b.co data:image/jpeg;base64,AAAA cs_test_a1b2c3d4e5f6g7 https://f.test/x?X-Goog-Signature=abc';
  const got = clean(dirty);
  for (const bit of ['abcdefgh1234', 'YWJj', 'eyJ', 'a@b.co', 'AAAA', 'Signature=abc', 'a1b2c3d4e5']) assert.ok(!got.includes(bit), bit);
  const deep = scrub({ to: { name: 'Ann', address: { line1: '1 Main', city: 'Neptune', postal_code: '07753', zipCode: '07753' } }, email: 'x', photo: 'zzz' });
  assert.ok(!/Ann|Main|Neptune|07753|zzz/.test(JSON.stringify(deep)));
});

test('prices and product numbers are read exactly, or not at all', () => {
  assert.deepEqual([...pricesFrom(' poster:12x16=1000/800, canvas:24x36=20000 ')], [['poster:12x16', { price: 1000, more: 800 }], ['canvas:24x36', { price: 20000, more: 20000 }]]);
  assert.equal(pricesFrom('').size, 0);
  for (const bad of ['poster:8x10=10', 'poster:8x10=9.99', 'poster:9x9=1000', 'mug:8x10=1000', '8x10=1000', 'poster:8x10=1000,poster:8x10=2000', 'poster:8x10', 'poster:8x10=-1000', 'poster:8x10=1000/1200']) assert.throws(() => pricesFrom(bad), /PRICES/);
  for (const bad of ['poster', 'poster=x', 'mug=1', 'framed=1', 'poster=1,poster=2', 'poster=1/']) assert.throws(() => codesFrom(bad), /PRINT_CODES/);
  assert.deepEqual(CODE_KEYS, ['poster', 'canvas', 'framed-black', 'framed-white', 'framed-oak']);
  assert.equal(press({}).printer.makes({ kind: 'framed', frame: 'oak' }), false, 'no number, not sold');
});

test('the dearest print pays its full price, the others the lower one', () => {
  const prices = pricesFrom('poster:12x16=1000/600,framed:12x16=3000/2500');
  const poster = { kind: 'poster', size: '12x16' }; const framed = { kind: 'framed', size: '12x16' };
  assert.deepEqual(pricesOf([poster], prices), [1000]);
  assert.deepEqual(pricesOf([poster, poster, poster], prices), [1000, 600, 600]);
  assert.deepEqual(pricesOf([poster, framed, framed], prices), [600, 3000, 2500]);
});

test('only framed prints have a frame', () => {
  assert.deepEqual(productOf({ kind: 'poster', size: '12x16' }), { kind: 'poster', size: '12x16', frame: null });
  assert.equal(productOf({ kind: 'canvas', size: '12x16', frame: 'black' }), null);
  assert.equal(productOf({ kind: 'framed', size: '12x16' }), null);
  assert.equal(title({ kind: 'canvas', size: '11x14' }, 'Nope'), '“Nope”: 11 x 14 in canvas');
  assert.deepEqual(publicCatalog(pricesFrom('canvas:12x16=2000')).kinds.map((k) => k.id), ['canvas']);
});
