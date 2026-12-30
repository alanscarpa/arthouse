import { test } from 'node:test';
import assert from 'node:assert/strict';
import sharp from 'sharp';
import { shop, jpeg, person, refused, db, PIECE } from './help.js';
import { colorsOf, checkPiece, sizesFor } from '../art.js';
import { printFile } from '../photo.js';
import { sizeOf } from '../catalog.js';
import { topRow, rowsOf, checkRows, pointsFrom } from '../rows.js';

const DAY = 24 * 3600_000;
const find = async (s, id) => (await s.art.list()).art.find((p) => p.id === id);

test('a new piece waits, shows once approved, and goes when taken off', async () => {
  const s = shop();
  const id = await s.art.add(PIECE, { '3x4': await jpeg(3600, 4800), '2x3': await jpeg(4800, 7200) });
  assert.match(id, /^nope-[0-9a-f]{6}$/);
  assert.equal(await find(s, id), undefined);
  assert.ok((await s.art.all('waiting')).some((p) => p.id === id));
  await s.art.setStatus(id, 'live');
  const p = await find(s, id);
  assert.deepEqual(p.sizes, ['12x16', '12x18', '16x24', '18x24', '24x36']);
  assert.deepEqual([p.title, p.genres, p.mood, p.tags, p.rooms, p.source, p.landscape, p.week], ['Nope', ['funny', 'words'], 'loud', ['dorm', 'words'], ['dorm'], 'words', false, 0]);
  assert.match(p.thumb, /^https:\/\/firebasestorage\.googleapis\.com\/v0\/b\/test-bucket\/o\/art%2Fnope-[0-9a-f]{6}%2Fthumb\.jpg\?alt=media$/);
  for (const hidden of ['files', 'status']) assert.ok(!(hidden in p));
  const thumb = await sharp(s.files.get(`art/${id}/thumb.jpg`)).metadata();
  assert.equal(thumb.height, 600);
  assert.equal(thumb.exif, undefined);
  assert.match(p.big, /big\.jpg/);
  assert.equal((await sharp(s.files.get(`art/${id}/big.jpg`)).metadata()).height, 2400);
  await s.art.setStatus(id, 'off');
  assert.equal(await find(s, id), undefined);
});

test('a piece comes only in sizes it prints well in and was made for', () => {
  const big = { width: 5400, height: 7200 };
  assert.deepEqual(sizesFor({ '3x4': big }, false), ['12x16', '18x24']);
  assert.deepEqual(sizesFor({ '3x4': { width: 1300, height: 1733 } }, false), ['12x16'], '72 dots per inch at 18x24 is too few');
  assert.deepEqual(sizesFor({ '4x5': { width: 6400, height: 8000 } }, false), ['8x10', '11x14', '16x20']);
  assert.deepEqual(sizesFor({ '2x3': { width: 7200, height: 4800 } }, true), ['12x18', '16x24', '24x36']);
});

test('what does not belong is turned away with a reason', async () => {
  const s = shop();
  for (const [change, reason] of [[{ title: '' }, /title/], [{ genres: ['Two Words'] }, /genres/], [{ genres: [] }, /genres/], [{ mood: 'happy' }, /mood/], [{ rooms: 'attic' }, /rooms/], [{ id: '../x' }, /id/], [{ tags: ['OK?'] }, /tags/], [{ source: 'pinterest' }, /source/], [{ source: 'museum' }, /credit/]]) {
    assert.throws(() => checkPiece({ ...PIECE, ...change }), reason);
  }
  await assert.rejects(s.art.add(PIECE, {}), /no print file/);
  await assert.rejects(s.art.add(PIECE, { '3x4': await jpeg(3000, 3000) }), /3000 x 3000/);
  await assert.rejects(s.art.add(PIECE, { '3x4': await jpeg(300, 400) }), /too small/);
  await assert.rejects(s.art.add(PIECE, { '3x4': await jpeg(3600, 4800), '2x3': await jpeg(7200, 4800) }), /stand and some lie/);
  assert.equal(s.files.size, 0);
});

test('"top this week" counts what people hang, once a visit, and forgets after seven days', async () => {
  const s = shop();
  const id = await s.piece({ title: 'Popular' });
  const ann = person();
  await s.art.liked(ann, { opened: [id, id], hung: [id], saved: [], bought: [id], extra: 1 });
  s.wait(6 * 60_000);
  assert.equal((await find(s, id)).week, 4);
  await s.art.liked(ann, { saved: [id, '__proto__', '../x', 5] });
  await s.art.liked(ann, {});
  await s.art.liked(ann, { opened: [id] });
  await assert.rejects(s.art.liked(ann, { opened: [id] }), refused(429));
  await assert.rejects(s.art.liked(person(), { opened: Array(101).fill(id) }), refused(400));
  s.wait(6 * 60_000);
  assert.equal((await find(s, id)).week, 10);
  s.wait(8 * DAY);
  assert.equal((await find(s, id)).week, 0);
});

test('colors are the ones that fill the picture', async () => {
  const red = await sharp({ create: { width: 100, height: 100, channels: 3, background: '#e01020' } }).composite([{ input: { create: { width: 100, height: 30, channels: 3, background: '#ffffff' } }, top: 0, left: 0 }]).png().toBuffer();
  assert.deepEqual(await colorsOf(red), [{ hex: '#e01020', share: 0.71 }, { hex: '#ffffff', share: 0.29 }]);
});

test('the file for the printer has the exact shape, and at least the 200 dots per inch it asks for', async () => {
  const small = await printFile(await jpeg(1205, 1600), sizeOf('12x16'), false);
  assert.deepEqual([small.width, small.height, small.dpi], [2400, 3200, 100]);
  const facts = await sharp(small.bytes).metadata();
  assert.deepEqual([facts.width, facts.height, facts.exif], [2400, 3200, undefined]);
  const big = await printFile(await jpeg(6000, 8000), sizeOf('12x16'), false);
  assert.deepEqual([big.width, big.dpi], [3600, 500]);
  const wide = await printFile(await jpeg(5400, 3600), sizeOf('24x36'), true);
  assert.deepEqual([wide.width, wide.height, wide.dpi], [7200, 4800, 150]);
});

const pieces = Array.from({ length: 10 }, (_, i) => ({ id: `p${i}`, genres: [i < 5 ? 'funny' : 'abstract'], tags: i % 2 ? ['bedroom'] : [], pick: i > 6 }));
const map = (o) => new Map(Object.entries(o));
const none = { hung: map({}), sold: map({}), fresh: map({}), people: 0 };

test('the top row is picks, then most hung, then top sellers, and never before the numbers are real', () => {
  const points = pointsFrom('hung=20/3, sold=5/3');
  const top = (hung, sold, p = points, people = 9) => topRow(pieces, { hung: map(hung), sold: map(sold), fresh: map(sold), people }, p);
  assert.deepEqual(top({}, {}), { id: 'our-picks', title: 'Our picks', why: null, pieces: ['p7', 'p8', 'p9'] });
  assert.equal(top({ p0: 500, p1: 500 }, {}).id, 'our-picks', 'two pieces are not a row');
  assert.equal(top({ p0: 5, p1: 5, p2: 5 }, {}).id, 'our-picks', 'too few in all');
  assert.deepEqual(top({ p0: 5, p1: 9, p2: 6 }, { p3: 4, p4: 0 }).pieces, ['p1', 'p2', 'p0']);
  const sellers = top({ p0: 5, p1: 9, p2: 6 }, { p3: 1, p4: 3, p5: 1, p6: -1 });
  assert.deepEqual([sellers.title, sellers.pieces], ['Top sellers', ['p4', 'p3', 'p5']]);
  assert.equal(top({ p0: 99, p1: 99, p2: 99 }, {}, {}).id, 'our-picks', 'no points set: never');
  const strict = pointsFrom('hung=20/3/5/10');
  assert.equal(top({ p0: 9, p1: 9, p2: 4 }, {}, strict, 50).id, 'our-picks', 'one piece is too weak');
  assert.equal(top({ p0: 9, p1: 9, p2: 5 }, {}, strict, 9).id, 'our-picks', 'too few people');
  assert.equal(top({ p0: 9, p1: 9, p2: 5 }, {}, strict, 10).id, 'most-hung');
  const old = topRow(pieces, { ...none, sold: map({ p0: 9, p1: 2, p2: 1 }), fresh: map({ p0: 0.5, p1: 2, p2: 1 }) }, points);
  assert.deepEqual(old.pieces, ['p1', 'p2', 'p0'], 'old sales count less');
  for (const bad of ['sold=5', 'likes=5/5', 'sold=5/1', 'sold=-1/5']) assert.throws(() => pointsFrom(bad), /TOP_ROW/);
});

test('our own rows keep their order and reason, and half-empty ones are left out', () => {
  const rows = checkRows([
    { id: 'over-the-bed', title: 'Over the bed', why: 'Calm ones', tags: ['bedroom'], pieces: ['p8', 'gone'] },
    { id: 'thin', title: 'Thin', pieces: ['p1'] },
    { id: 'abstract', title: 'Abstract', genres: ['abstract'] },
    { id: 'sets', title: 'Sets of three', sets: [['p1', 'p2', 'p3'], ['p1', 'gone', 'p3']] },
  ]);
  const all = rowsOf(pieces, rows, none, {});
  assert.deepEqual(all.map((r) => r.id), ['our-picks', 'over-the-bed', 'abstract', 'sets', 'just-in']);
  assert.deepEqual(all[3].sets, [['p1', 'p2', 'p3']], 'a set with a missing piece goes');
  assert.deepEqual(all[1], { id: 'over-the-bed', title: 'Over the bed', why: 'Calm ones', pieces: ['p8', 'p1', 'p3', 'p5', 'p7', 'p9'] });
  assert.deepEqual(rowsOf([], rows, none, {}), []);
  for (const bad of [{}, [{ id: 'A b', title: 'x', tags: ['a'] }], [{ id: 'a', title: '', tags: ['a'] }], [{ id: 'a', title: 'x' }], [{ id: 'a', title: 'x', tags: 'bed' }], [{ id: 'a', title: 'x', sets: [['p1']] }], [{ id: 'a', title: 'x', tags: ['a'] }, { id: 'a', title: 'y', tags: ['a'] }]]) assert.throws(() => checkRows(bad));
});

test('a sale counts the piece and the day, once, not who bought it, and a refund takes it off', async () => {
  const s = shop({ live: true });
  const id = await s.piece({ title: 'Sold one' });
  const uid = person();
  const want = { items: [1, 2].map(() => ({ kind: 'poster', size: '12x16', frame: null, art: id })) };
  const { id: order, session } = await s.toPaid(uid, want);
  await s.orders.stripeEvent(s.paidEvent(order, session)); // Stripe says it twice
  const today = db.doc(`taste/${new Date().toISOString().slice(0, 10)}`);
  const count = async () => (await today.get()).get('sold')?.[id];
  assert.equal(await count(), 2);
  assert.ok(!JSON.stringify((await today.get()).data()).includes(uid) && !JSON.stringify((await today.get()).data()).includes(order));
  const refund = { type: 'charge.refunded', livemode: true, data: { object: { refunded: true, payment_intent: `pi_${order}` } } };
  await s.orders.stripeEvent(refund);
  await s.orders.stripeEvent(refund);
  assert.equal(await count(), 0);

  const trial = shop();
  const other = await trial.piece({ title: 'Test sale' });
  await trial.toPaid(person(), { items: [{ kind: 'poster', size: '12x16', frame: null, art: other }] });
  assert.equal((await today.get()).get('sold')[other], undefined, 'test orders never count');
});

test('picks and rows we set show in the list', async () => {
  const s = shop();
  const mine = [];
  for (const title of ['One', 'Two', 'Three']) { s.wait(1000); mine.push(await s.piece({ title, tags: ['row-test'] })); }
  await s.art.setPick(mine[0], true);
  await s.art.setRows([{ id: 'row-test', title: 'Row test', why: 'To see it work', tags: ['row-test'] }]);
  const { art, rows } = await s.art.list();
  assert.equal(art.find((p) => p.id === mine[0]).pick, true);
  assert.deepEqual(rows.find((r) => r.id === 'row-test'), { id: 'row-test', title: 'Row test', why: 'To see it work', pieces: [mine[2], mine[1], mine[0]] });
  await assert.rejects(s.art.setRows([{ id: 'x', title: 'No content' }]), /what goes in it/);
});

test('a piece can bring its own id, once, and people who hang are counted once a day without their name', async () => {
  const s = shop();
  const id = `mine-${person()}`;
  assert.equal(await s.art.add({ ...PIECE, id }, { '2x3': await jpeg(2400, 3600) }), id);
  await assert.rejects(s.art.add({ ...PIECE, id }, { '2x3': await jpeg(2400, 3600) }), /already/);
  s.wait(400 * DAY); // a day of its own
  const today = db.doc(`taste/${new Date(Date.now() + 400 * DAY).toISOString().slice(0, 10)}`);
  const [ann, bob] = [person(), person()];
  await s.art.liked(ann, { opened: [id] });
  await s.art.liked(ann, { hung: [id] });
  await s.art.liked(ann, { hung: [id] });
  await s.art.liked(bob, { hung: [id] });
  const d = (await today.get()).data();
  assert.deepEqual([d.hangers, d.hung[id]], [2, 3]);
  assert.ok(!JSON.stringify(d).includes(ann));
});
