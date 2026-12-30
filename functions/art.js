// The art people can buy: a list the app reads, with a genre and tags to sort by.
//
// One piece is a document in `art` and a few files in `art/{id}/`:
//   print-3x4.jpg, print-4x5.jpg, print-2x3.jpg   what gets printed, one for each shape it comes in. Closed.
//   view.jpg, thumb.jpg                           what the app shows. Open to read (storage.rules).
// New pieces start as "waiting" and only show in the app once they are approved (tools/art.js).

import { randomBytes } from 'node:crypto';
import sharp from 'sharp';
import { HttpError } from './errors.js';
import { SIZES, MIN_DPI, sizeOf } from './catalog.js';
import { inches, MAX_PIXELS } from './photo.js';
import { rowsOf, checkRows } from './rows.js';

const DAY = 24 * 3600_000;
const WINDOW = 28; // days of hanging and buying behind the top row
const SLUG = /^[a-z0-9]+(-[a-z0-9]+)*$/;
const ART_ID = /^[a-z0-9-]{3,60}$/;
export const SOURCES = ['words', 'museum', 'ai', 'own'];
export const SHAPES = { '3x4': 3 / 4, '4x5': 4 / 5, '2x3': 2 / 3 };
/** 11x14 is cut from 4x5: 1.8% of the width goes. More than this is never cut off a piece. */
export const ART_SLACK = 0.02;
const LIST_MOST = 500;
const LIKED = ['opened', 'hung', 'saved'];
const WEIGHT = { opened: 1, hung: 3, saved: 5 };

/** The shape a size is printed from, or null when a piece doesn't come in it. */
export function shapeFor(size, files) {
  const near = Object.keys(files).filter((s) => Math.abs(size.width / size.height / SHAPES[s] - 1) <= ART_SLACK);
  return near[0] ?? null;
}

/** The sizes a piece prints well in. Files are `{ '3x4': { width, height } }`, in pixels, as they hang. */
export function sizesFor(files, landscape) {
  return SIZES.filter((size) => {
    const shape = shapeFor(size, files);
    if (!shape) return false;
    const [wide, high] = inches(size, landscape);
    return Math.min(files[shape].width / wide, files[shape].height / high) >= Math.max(MIN_DPI, 100);
  }).map((s) => s.id);
}

/** Up to four colors that fill most of a picture, biggest first, so the app can match a room. */
export async function colorsOf(bytes) {
  const { data } = await sharp(bytes).flatten({ background: '#ffffff' }).resize(48, 48, { fit: 'fill', kernel: 'nearest' }).toColourspace('srgb').raw().toBuffer({ resolveWithObject: true });
  const boxes = new Map();
  for (let i = 0; i < data.length; i += 3) {
    const key = (data[i] >> 5) * 64 + (data[i + 1] >> 5) * 8 + (data[i + 2] >> 5);
    const box = boxes.get(key) ?? [0, 0, 0, 0];
    for (let c = 0; c < 3; c += 1) box[c] += data[i + c];
    box[3] += 1;
    boxes.set(key, box);
  }
  const all = [...boxes.values()].map(([r, g, b, n]) => ({ rgb: [r / n, g / n, b / n], n })).sort((a, b) => b.n - a.n);
  const picked = [];
  for (const { rgb, n } of all) {
    if (n < 40 || picked.length === 4) break; // under 2% of the picture
    if (picked.every((p) => Math.hypot(...p.map((v, c) => v - rgb[c])) > 60)) picked.push(rgb);
  }
  return (picked.length ? picked : [all[0].rgb]).map((rgb) => `#${rgb.map((v) => Math.round(v).toString(16).padStart(2, '0')).join('')}`);
}

/** What is wrong with a piece before it goes in. Throws a plain line. */
export function checkPiece(piece) {
  const no = (what) => { throw new Error(`This piece can't go in: ${what}`); };
  if (typeof piece?.title !== 'string' || !piece.title.trim() || piece.title.length > 60) no('title needs 1 to 60 letters');
  if (!SLUG.test(piece.genre ?? '') || piece.genre.length > 30) no('genre needs to be one word like "abstract" or "line-art"');
  if (!Array.isArray(piece.tags) || piece.tags.length > 15 || !piece.tags.every((t) => typeof t === 'string' && t.length <= 30 && SLUG.test(t))) no('tags need to be up to 15 words like "kitchen"');
  if (!SOURCES.includes(piece.source)) no(`source is one of ${SOURCES.join(', ')}`);
  if (piece.source === 'museum' && !piece.credit) no('museum pieces need a credit');
  if (piece.credit != null && (typeof piece.credit !== 'string' || piece.credit.length > 200)) no('credit is up to 200 letters');
}

export function createArt({ db, bucket, limits, points = () => ({}), now = Date.now, FieldValue }) {
  const art = db.collection('art');
  const day = (ms = now()) => new Date(ms).toISOString().slice(0, 10);
  const link = (id, file) => `https://firebasestorage.googleapis.com/v0/b/${bucket.name}/o/${encodeURIComponent(`art/${id}/${file}`)}?alt=media`;
  let kept = null; // the list, for five minutes, so a busy hour isn't a thousand database reads

  /** What happened to each piece lately: a score for the last 7 days, and how often it was hung and sold in the last 28. */
  async function counted() {
    const week = new Map(), hung = new Map(), sold = new Map();
    const days = await db.getAll(...Array.from({ length: WINDOW }, (_, i) => db.doc(`taste/${day(now() - i * DAY)}`)));
    const into = (map, counts) => { for (const [id, n] of Object.entries(counts ?? {})) map.set(id, (map.get(id) ?? 0) + n); };
    days.forEach((d, i) => { if (i < 7) into(week, d.get('scores')); into(hung, d.get('hung')); into(sold, d.get('sold')); });
    return { week, hung, sold };
  }

  return {
    /** Every live piece, newest first, and the rows to browse them in (rows.js). */
    async list() {
      if (kept && kept.until > now()) return kept.all;
      const [found, counts, written] = await Promise.all([
        art.where('status', '==', 'live').orderBy('addedAt', 'desc').limit(LIST_MOST).get(), counted(), db.doc('shop/rows').get(),
      ]);
      const pieces = found.docs.map((d) => {
        const p = d.data();
        return {
          id: d.id, title: p.title, genre: p.genre, tags: p.tags, colors: p.colors, credit: p.credit ?? null, pick: p.pick === true,
          landscape: p.landscape, sizes: p.sizes, width: p.view.width, height: p.view.height,
          view: link(d.id, 'view.jpg'), thumb: link(d.id, 'thumb.jpg'),
          addedAt: p.addedAt.toMillis(), week: counts.week.get(d.id) ?? 0,
        };
      });
      const all = { art: pieces, rows: rowsOf(pieces, written.get('rows') ?? [], counts, points()) };
      kept = { all, until: now() + 5 * 60_000 };
      return all;
    },

    /**
     * Counts what was bought, inside the payment's own transaction: only which piece and on which day,
     * never who or which order. `by` is -1 when an order is refunded.
     */
    sold(t, pieces, when = now(), by = 1) {
      const often = {};
      for (const id of pieces) often[id] = (often[id] ?? 0) + by;
      if (pieces.length) t.set(db.doc(`taste/${day(when)}`), { sold: Object.fromEntries(Object.entries(often).map(([id, n]) => [id, FieldValue.increment(n)])), until: new Date(when + 40 * DAY) }, { merge: true });
    },

    /** The picture to print for a piece someone is buying. */
    async toPrint(id, sizeId) {
      const gone = () => new HttpError(404, 'That piece isn’t for sale any more.');
      if (typeof id !== 'string' || !ART_ID.test(id)) throw gone();
      const doc = await art.doc(id).get();
      if (!doc.exists || doc.get('status') !== 'live') throw gone();
      if (!doc.get('sizes').includes(sizeId)) throw new HttpError(400, 'That piece doesn’t come in this size.');
      const shape = shapeFor(sizeOf(sizeId), doc.get('files'));
      const [bytes] = await bucket.file(`art/${id}/print-${shape}.jpg`).download();
      return { title: doc.get('title'), landscape: doc.get('landscape'), bytes };
    },

    /**
     * What one person looked at, in one go: `{opened: [ids], hung: [ids], saved: [ids]}`. Kept as one
     * number for each piece and day. Who it was is not written down, only how often they called today.
     */
    async liked(uid, body) {
      const add = {}, hung = {};
      for (const what of LIKED) {
        const ids = body?.[what] ?? [];
        if (!Array.isArray(ids) || ids.length > 100) throw new HttpError(400, 'That didn’t arrive in one piece.');
        for (const id of new Set(ids)) if (typeof id === 'string' && ART_ID.test(id)) {
          add[id] = (add[id] ?? 0) + WEIGHT[what];
          if (what === 'hung') hung[id] = FieldValue.increment(1);
        }
      }
      if (Object.keys(add).length === 0) return;
      const mine = db.doc(`usage/${uid}_${day()}`);
      await db.runTransaction(async (t) => {
        const used = (await t.get(mine)).get('liked') ?? 0;
        if (used >= limits.liked) throw new HttpError(429, 'Enough for today', { reason: 'limit' });
        t.set(mine, { liked: used + 1, until: new Date(now() + 3 * DAY) }, { merge: true });
        // merge adds to each piece's score and leaves the others alone
        t.set(db.doc(`taste/${day()}`), { scores: Object.fromEntries(Object.entries(add).map(([id, n]) => [id, FieldValue.increment(n)])), hung, until: new Date(now() + 40 * DAY) }, { merge: true });
      });
    },

    /** Puts a new piece in, waiting for approval. `prints` is `{ '3x4': bytes, … }`. Used by tools/art.js only. */
    async add(piece, prints) {
      checkPiece(piece);
      const files = {}; let landscape = null; let best = null;
      if (Object.keys(prints).length === 0) throw new Error('This piece can\'t go in: no print file');
      for (const [shape, bytes] of Object.entries(prints)) {
        if (!SHAPES[shape]) throw new Error(`This piece can't go in: "${shape}" is not a shape we print`);
        const facts = await sharp(bytes, { limitInputPixels: MAX_PIXELS * 2 }).metadata();
        const { width, height } = facts.autoOrient;
        const lying = width > height;
        if (Math.abs((lying ? height / width : width / height) / SHAPES[shape] - 1) > 0.01) throw new Error(`This piece can't go in: print-${shape} is ${width} x ${height}`);
        if (landscape !== null && landscape !== lying) throw new Error('This piece can\'t go in: some files stand and some lie');
        landscape = lying;
        files[shape] = { width, height };
        if (!best || shape === '3x4') best = bytes;
      }
      const sizes = sizesFor(files, landscape);
      if (sizes.length === 0) throw new Error('This piece can\'t go in: too small for every size');
      const id = `${piece.title.toLowerCase().normalize('NFKD').replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 40) || 'piece'}-${randomBytes(3).toString('hex')}`;
      const save = (name, bytes, open) => bucket.file(`art/${id}/${name}`).save(bytes, { resumable: false, contentType: 'image/jpeg', metadata: { cacheControl: open ? 'public, max-age=31536000, immutable' : 'private, no-store' } });
      const small = (side) => sharp(best, { limitInputPixels: MAX_PIXELS * 2 }).autoOrient().resize(side, side, { fit: 'inside', withoutEnlargement: true }).flatten({ background: '#ffffff' }).toColourspace('srgb').jpeg({ quality: 86 }).toBuffer({ resolveWithObject: true });
      const [view, thumb, colors] = [await small(1800), await small(600), await colorsOf(best)];
      for (const [shape, bytes] of Object.entries(prints)) {
        await save(`print-${shape}.jpg`, await sharp(bytes, { limitInputPixels: MAX_PIXELS * 2 }).autoOrient().resize(8500, 8500, { fit: 'inside', withoutEnlargement: true }).flatten({ background: '#ffffff' }).toColourspace('srgb').jpeg({ quality: 95, chromaSubsampling: '4:4:4' }).toBuffer(), false);
      }
      await save('view.jpg', view.data, true);
      await save('thumb.jpg', thumb.data, true);
      await art.doc(id).create({
        title: piece.title.trim(), genre: piece.genre, tags: [...new Set(piece.tags)], source: piece.source, credit: piece.credit ?? null,
        colors, landscape, sizes, files, view: { width: view.info.width, height: view.info.height }, status: 'waiting', addedAt: new Date(now()),
      });
      return id;
    },

    async setStatus(id, status) {
      if (!['waiting', 'live', 'off'].includes(status)) throw new Error('Status is waiting, live or off');
      await art.doc(id).update({ status });
      kept = null;
    },

    /** Puts a piece in "Our picks", or takes it out. */
    async setPick(id, pick) {
      await art.doc(id).update({ pick });
      kept = null;
    },

    /** The rows we write ourselves, all at once. */
    async setRows(rows) {
      await db.doc('shop/rows').set({ rows: checkRows(rows) });
      kept = null;
    },

    async all(status) {
      const found = await art.where('status', '==', status).limit(LIST_MOST).get();
      return found.docs.map((d) => ({ id: d.id, title: d.get('title'), genre: d.get('genre'), sizes: d.get('sizes') }));
    },
  };
}
