import { test } from 'node:test';
import assert from 'node:assert/strict';
import sharp from 'sharp';
import { shop, jpeg, person, refused, db, PIECE } from './help.js';
import { colorsOf, checkPiece, sizesFor } from '../art.js';
import { printFile } from '../photo.js';
import { sizeOf } from '../catalog.js';

const DAY = 24 * 3600_000;
const find = async (s, id) => (await s.art.list()).find((p) => p.id === id);

test('a new piece waits, shows once approved, and goes when taken off', async () => {
  const s = shop();
  const id = await s.art.add(PIECE, { '3x4': await jpeg(3600, 4800), '2x3': await jpeg(4800, 7200) });
  assert.match(id, /^nope-[0-9a-f]{6}$/);
  assert.equal(await find(s, id), undefined);
  assert.ok((await s.art.all('waiting')).some((p) => p.id === id));
  await s.art.setStatus(id, 'live');
  const p = await find(s, id);
  assert.deepEqual(p.sizes, ['12x16', '18x24', '24x36']);
  assert.deepEqual([p.title, p.genre, p.tags, p.landscape, p.week], ['Nope', 'funny', ['dorm', 'words'], false, 0]);
  assert.match(p.thumb, /^https:\/\/firebasestorage\.googleapis\.com\/v0\/b\/test-bucket\/o\/art%2Fnope-[0-9a-f]{6}%2Fthumb\.jpg\?alt=media$/);
  for (const hidden of ['files', 'status', 'source']) assert.ok(!(hidden in p));
  const thumb = await sharp(s.files.get(`art/${id}/thumb.jpg`)).metadata();
  assert.equal(thumb.height, 600);
  assert.equal(thumb.exif, undefined);
  await s.art.setStatus(id, 'off');
  assert.equal(await find(s, id), undefined);
});

test('a piece comes only in sizes it prints well in and was made for', () => {
  const big = { width: 5400, height: 7200 };
  assert.deepEqual(sizesFor({ '3x4': big }, false), ['12x16', '18x24']);
  assert.deepEqual(sizesFor({ '3x4': { width: 1300, height: 1733 } }, false), ['12x16'], '72 dots per inch at 18x24 is too few');
  assert.deepEqual(sizesFor({ '4x5': { width: 6400, height: 8000 } }, false), ['8x10', '11x14', '16x20']);
  assert.deepEqual(sizesFor({ '2x3': { width: 7200, height: 4800 } }, true), ['24x36']);
});

test('what does not belong is turned away with a reason', async () => {
  const s = shop();
  for (const [change, reason] of [[{ title: '' }, /title/], [{ genre: 'Two Words' }, /genre/], [{ tags: ['OK?'] }, /tags/], [{ source: 'pinterest' }, /source/], [{ source: 'museum' }, /credit/]]) {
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
  assert.deepEqual(await colorsOf(red), ['#e01020', '#ffffff']);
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
