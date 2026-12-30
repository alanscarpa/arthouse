import { test } from 'node:test';
import assert from 'node:assert/strict';
import sharp from 'sharp';
import { shop, jpeg, person, refused, db, lines, HOME, one } from './help.js';
import { photoPath, newOrderId, KEEP_PHOTO_DAYS, KEEP_ADDRESS_DAYS } from '../orders.js';
import { PrintRefused } from '../printer.js';

const DAY = 24 * 3600_000;
const WANT = one();

test('from the first tap to the front door', async () => {
  const s = shop();
  const ann = person();
  const { id, session } = await s.toCheckout(ann, one({ size: '18x24', frame: 'oak', landscape: true }));
  assert.equal(await s.status(id), 'checkout');
  const body = s.asked[0];
  assert.equal(body.line_items[0].price_data.unit_amount, 3000);
  assert.deepEqual(body.shipping_address_collection.allowed_countries, ['US']);
  assert.match(body.line_items[0].price_data.product_data.name, /^Your photo: 18 x 24 in framed print, oak$/);
  assert.deepEqual(await s.orders.list(ann), [], 'not shown before it is paid');

  await s.orders.stripeEvent(s.paidEvent(id, session));
  assert.equal(await s.status(id), 'printing');
  assert.equal(s.sent.length, 1);
  const { photoUrl, ...item } = s.sent[0].items[0];
  assert.deepEqual(item, { kind: 'framed', size: '18x24', frame: 'oak', landscape: true });
  assert.match(photoUrl, new RegExp(id));

  await s.orders.printed(id, { status: 'shipped', said: 'shipped', tracking: 'https://track.test/1' }, `g-${id}`);
  await s.orders.printed(id, { status: 'printing', said: 'printed', tracking: null }, `g-${id}`); // late news
  const [mine] = await s.orders.list(ann);
  assert.equal(mine.status, 'shipped');
  assert.equal(mine.tracking, 'https://track.test/1');
  assert.equal(mine.test, true);
  for (const hidden of ['uid', 'to', 'email', 'stripe', 'print', 'trouble']) assert.ok(!(hidden in mine), `${hidden} reaches the phone`);
});

test('the printed file has no location or other hidden data', async () => {
  const s = shop();
  const ann = person();
  const before = await jpeg(1200, 1600);
  assert.ok((await sharp(before).metadata()).exif, 'the test photo has some');
  const { id } = await s.orders.create(ann, WANT);
  await s.orders.photo(ann, id, 0, before);
  const kept = s.files.get(photoPath(id));
  assert.equal((await sharp(kept).metadata()).exif, undefined);
  assert.ok(!kept.includes('SECRET-EXIF'));
});

test('the price comes from the server, whatever the phone says', async () => {
  const s = shop();
  const order = await s.orders.create(person(), { ...one({ price: 1 }), price: 1, live: true, status: 'paid' });
  assert.equal(order.price, 2000);
  assert.equal(order.status, 'new');
  assert.equal(order.test, true);
});

test('what is asked for is checked', async () => {
  const s = shop();
  const bad_ = [{ size: '99x99' }, { size: '__proto__' }, { size: '11x14' }, { frame: 'gold' }, { frame: null }, { kind: 'mug' }, { kind: 'constructor' }, { kind: 'poster' }, { landscape: 'yes' }, { art: 5 }, { art: '' }].map(one);
  for (const bad of [null, {}, { items: [] }, { items: [null] }, { items: 'x' }, { items: Array(7).fill(WANT.items[0]) }, ...bad_]) {
    await assert.rejects(s.orders.create(person(), bad), refused(400));
  }
});

test("nobody can see, change or pay someone else's order", async () => {
  const s = shop();
  const ann = person(); const bea = person();
  const { id } = await s.orders.create(ann, WANT);
  await assert.rejects(s.orders.one(bea, id), refused(404));
  await assert.rejects(s.orders.photo(bea, id, 0, await jpeg(1200, 1600)), refused(404));
  await assert.rejects(s.orders.checkout(bea, id), refused(404));
  for (const odd of ['', '../x', 'a/b', 'ABCDEFGHJ0', undefined]) await assert.rejects(s.orders.one(ann, odd), refused(404));
  await s.toPaid(ann);
  assert.deepEqual(await s.orders.list(bea), []);
});

test('photos that would print badly, or are not photos, are refused', async () => {
  const s = shop();
  const ann = person();
  const make = async (size) => (await s.orders.create(ann, one({ size }))).id;
  await assert.rejects(s.orders.photo(ann, await make('24x36'), 0, await jpeg(1200, 1800)), refused(422, 'small'));
  await assert.rejects(s.orders.photo(ann, await make('12x16'), 0, await jpeg(1600, 1200)), refused(422, 'shape'));
  await assert.rejects(s.orders.photo(ann, await make('12x16'), 0, Buffer.from('<svg xmlns="http://www.w3.org/2000/svg"/>')), refused(415));
  await assert.rejects(s.orders.photo(ann, await make('12x16'), 0, Buffer.from([0xff, 0xd8, 1, 2, 3])), refused(415));
  await assert.rejects(s.orders.photo(ann, await make('12x16'), 0, Buffer.alloc(0)), refused(400));
  assert.equal(s.files.size, 0);
});

test('a photo can be sent three times, then no more', async () => {
  const s = shop();
  const ann = person();
  const { id } = await s.orders.create(ann, WANT);
  const photo = await jpeg(1200, 1600);
  for (let i = 0; i < 3; i += 1) await s.orders.photo(ann, id, 0, photo);
  await assert.rejects(s.orders.photo(ann, id, 0, photo), refused(429));
});

test('no payment page without a photo, and no new photo once it is open', async () => {
  const s = shop();
  const ann = person();
  const { id } = await s.orders.create(ann, WANT);
  await assert.rejects(s.orders.checkout(ann, id), refused(409));
  const open = await s.toCheckout(ann);
  await assert.rejects(s.orders.photo(ann, open.id, 0, await jpeg(1200, 1600)), refused(409));
});

test('two taps on buy open one and the same payment page', async () => {
  const s = shop();
  const ann = person();
  const { id } = await s.orders.create(ann, WANT);
  await s.orders.photo(ann, id, 0, await jpeg(1200, 1600));
  const [a, b] = await Promise.all([s.orders.checkout(ann, id), s.orders.checkout(ann, id)]);
  assert.equal(a.url, b.url);
  assert.equal((await s.orders.checkout(ann, id)).url, a.url);
});

test('one over the limit is refused, for one person and for everyone', async () => {
  const s = shop({ limits: { person: 2 } });
  const ann = person();
  const tries = await Promise.allSettled([1, 2, 3, 4].map(() => s.orders.create(ann, WANT)));
  assert.equal(tries.filter((t) => t.status === 'fulfilled').length, 2, 'four at once, two get through');
  await assert.rejects(s.orders.create(ann, WANT), refused(429, 'limit'));
  await assert.rejects(shop({ limits: { everyone: 0 } }).orders.create(person(), WANT), refused(503, 'full'));
  s.wait(DAY);
  await s.orders.create(ann, WANT); // a new day
});

test('Stripe telling us twice prints once', async () => {
  const s = shop();
  const { id, session } = await s.toCheckout(person());
  await Promise.all([1, 2, 3].map(() => s.orders.stripeEvent(s.paidEvent(id, session))));
  await s.orders.send(id);
  assert.equal(s.sent.length, 1);
});

test('a payment that does not match its order is not printed, and calls for a person', async () => {
  const cases = [{ amount_subtotal: 100 }, { currency: 'eur' }, { id: 'cs_test_other' }, { collected_information: null },
    { collected_information: { shipping_details: { name: 'X', address: { ...HOME, country: 'CA' } } } }];
  for (const change of cases) {
    const s = shop();
    const { id, session } = await s.toCheckout(person());
    lines.length = 0;
    await s.orders.stripeEvent(s.paidEvent(id, session, change));
    assert.equal(await s.status(id), 'problem', JSON.stringify(change));
    assert.equal(s.sent.length, 0);
    assert.ok(lines.some((l) => l.includes('paid-not-printed') && l.includes('"ERROR"')));
  }
});

test('unpaid, wrong mode and unknown events print nothing', async () => {
  const s = shop();
  const { id, session } = await s.toCheckout(person());
  await s.orders.stripeEvent(s.paidEvent(id, session, { payment_status: 'unpaid' }));
  await s.orders.stripeEvent({ ...s.paidEvent(id, session), livemode: true });
  await s.orders.stripeEvent(s.paidEvent(id, session, { metadata: {} }));
  await s.orders.stripeEvent({ type: 'customer.created', livemode: false, data: { object: {} } });
  assert.equal(await s.status(id), 'checkout');
  assert.equal(s.sent.length, 0);
});

test('a test order never reaches the live printer', async () => {
  const test_ = shop({ printer: { create: async () => { throw new Error('down'); } } });
  const { id } = await test_.toPaid(person());
  assert.equal(await test_.status(id), 'paid');
  const live = shop({ live: true });
  await live.orders.send(id);
  assert.equal(live.sent.length, 0);
});

test('printer down: tried again later, looked up first, never sent twice', async () => {
  let up = false; let made = 0; let found = null;
  const s = shop({ printer: {
    find: async () => found,
    create: async ({ id }) => { made += 1; if (!up) { found = `g-${id}`; throw new Error('timed out after it arrived'); } return `new-${id}`; },
  } });
  const { id } = await s.toPaid(person());
  assert.equal(await s.status(id), 'paid');
  up = true;
  await s.orders.send(id);
  assert.equal(await s.status(id), 'printing');
  assert.equal(made, 1);
  assert.equal((await s.doc(id)).print.id, `g-${id}`);
});

test('printer refuses, or stays away too long: a person is called', async () => {
  const no = shop({ printer: { create: async () => { throw new PrintRefused('no', 'Lumaprints 400: bad state'); } } });
  const a = await no.toPaid(person());
  assert.equal(await no.status(a.id), 'problem');
  const down = shop({ printer: { create: async () => { throw new Error('down'); } } });
  const b = await down.toPaid(person());
  for (let i = 0; i < 5; i += 1) await down.orders.send(b.id).catch(() => {});
  assert.equal(await down.status(b.id), 'problem');
});

test('never paid: order and photo go', async () => {
  const s = shop();
  const { id, session } = await s.toCheckout(person());
  assert.equal(s.files.size, 1);
  await s.orders.stripeEvent({ type: 'checkout.session.expired', livemode: false, data: { object: { id: session, metadata: { orderId: id } } } });
  assert.equal(await s.status(id), 'expired');
  assert.equal(s.files.size, 0);
  // and when Stripe never tells us
  const other = await s.toCheckout(person());
  s.wait(DAY + 1000);
  await s.orders.sweep();
  assert.equal(await s.status(other.id), 'expired');
  assert.equal(s.files.size, 0);
});

test('photo gone after 30 days, address after 180, unless a person still has to look', async () => {
  const s = shop({ printer: { get: async () => ({ status: 'shipped', said: 'Shipped', tracking: null }) } });
  const { id } = await s.toPaid(person());
  const stuck = shop({ printer: { create: async () => { throw new PrintRefused('no', ''); } } });
  const bad = await stuck.toPaid(person());
  await s.orders.sweep();
  assert.equal(await s.status(id), 'shipped');
  s.wait((KEEP_PHOTO_DAYS - 1) * DAY); await s.orders.sweep();
  assert.equal(s.files.size, 1);
  s.wait(2 * DAY); await s.orders.sweep();
  assert.equal(s.files.size, 0);
  assert.ok((await s.doc(id)).to);
  s.wait((KEEP_ADDRESS_DAYS - KEEP_PHOTO_DAYS) * DAY); await s.orders.sweep();
  assert.equal((await s.doc(id)).to, null);
  assert.equal((await s.doc(id)).email, null);
  assert.ok((await stuck.doc(bad.id)).to, 'kept while it is a problem');
  assert.equal(stuck.files.size, 1);
});

test('a refund in Stripe shows in the app', async () => {
  const s = shop();
  const { id } = await s.toPaid(person());
  await s.orders.stripeEvent({ type: 'charge.refunded', livemode: false, data: { object: { refunded: true, payment_intent: `pi_${id}` } } });
  assert.equal(await s.status(id), 'refunded');
});

test('names, addresses, emails, photos and signed links stay out of the log', async () => {
  lines.length = 0;
  const s = shop({ printer: { create: async () => { throw new PrintRefused('no', 'Lumaprints 400: {"email":"secret.buyer@example.com"} https://files.test/a?sig=SECRET-SIGNATURE'); } } });
  await s.toPaid(person());
  const all = lines.join('\n');
  assert.ok(all.includes('paid-not-printed'));
  for (const secret of ['Secret Buyer', 'Secret Street', 'secret.buyer', 'SECRET-SIGNATURE', 'SECRET-EXIF']) assert.ok(!all.includes(secret), `${secret} is in the log`);
});

test('order numbers are easy to read out and hard to guess', () => {
  const many = new Set(Array.from({ length: 2000 }, newOrderId));
  assert.equal(many.size, 2000);
  for (const id of many) assert.match(id, /^[A-HJKMNP-Z2-9]{10}$/);
});

const SET = { items: ['12x16', '12x16', '18x24'].map((size) => ({ kind: 'poster', size })) };

test('three posters in one order: one price with the lower price for the smaller ones, one parcel', async () => {
  const s = shop();
  const [a, b] = [await s.piece({ title: 'Nope' }), await s.piece({ title: 'Bruh' })];
  const want = { items: [{ ...SET.items[0], art: a }, { ...SET.items[1], art: b }, { ...SET.items[2], landscape: false }] };
  const ann = person();
  const made = await s.orders.create(ann, want);
  assert.equal(made.price, 2500 + 900 + 900);
  assert.equal(made.status, 'new', 'one photo is still missing');
  await assert.rejects(s.orders.checkout(ann, made.id), refused(409));
  await assert.rejects(s.orders.photo(ann, made.id, 0, await jpeg(1200, 1600)), refused(404), 'art can not be swapped for something else');
  await assert.rejects(s.orders.photo(ann, made.id, 5, await jpeg(1200, 1600)), refused(404));
  const { id, session } = await s.toCheckout(ann, want);
  const names = s.asked[0].line_items.map((l) => [l.price_data.product_data.name, l.price_data.unit_amount]);
  assert.deepEqual(names, [['“Nope”: 12 x 16 in poster', 900], ['“Bruh”: 12 x 16 in poster', 900], ['Your photo: 18 x 24 in poster', 2500]]);
  assert.ok(s.asked[0].custom_text, 'the rights line is there for the photo');
  await s.orders.stripeEvent(s.paidEvent(id, session));
  assert.equal(await s.status(id), 'printing');
  assert.equal(s.sent.length, 1);
  assert.equal(new Set(s.sent[0].items.map((i) => i.photoUrl)).size, 3);
});

test('a piece of art needs no upload and no rights line, and stays with its order', async () => {
  const s = shop();
  const art = await s.piece();
  const { id } = await s.toCheckout(person(), { items: [{ kind: 'poster', size: '12x16', art }] });
  assert.equal(s.asked[0].custom_text, undefined);
  await s.art.setStatus(art, 'off');
  assert.ok(s.files.has(photoPath(id, 0)));
  const count = s.files.size;
  await assert.rejects(s.orders.create(person(), { items: [{ kind: 'poster', size: '12x16', art }] }), refused(404));
  await assert.rejects(s.orders.create(person(), { items: [{ kind: 'poster', size: '12x16', art: '../orders' }] }), refused(404));
  const other = await s.piece();
  await assert.rejects(s.orders.create(person(), { items: [{ kind: 'poster', size: '12x16', art: other }, { kind: 'framed', size: '24x36', frame: 'oak', art: other }] }), refused(400));
  assert.equal(s.files.size, count + 4, 'the half-made order left nothing behind');
});

test("our own card not charged: a person is told, the customer's order goes on", async () => {
  const s = shop({ printer: { get: async () => ({ status: 'printing', said: 'Pending Payment', tracking: null, unpaid: true }) } });
  const { id } = await s.toPaid(person());
  lines.length = 0;
  await s.orders.sweep();
  assert.ok(!lines.some((l) => l.includes('our card') && l.includes(id)), 'not in the first hours');
  s.wait(7 * 3600_000);
  await s.orders.sweep();
  assert.ok(lines.some((l) => l.includes('our card') && l.includes(id)));
  assert.equal(await s.status(id), 'printing');
});
