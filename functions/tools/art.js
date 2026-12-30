// Puts art into the app and approves it. Needs sign-in to the Firebase project on this computer
// (gcloud auth application-default login) and its bucket in ART_BUCKET.
//
//   node tools/art.js check <folder>     says what is wrong with a piece, touches nothing online
//   node tools/art.js add <folder>…      puts pieces in as "waiting"
//   node tools/art.js list waiting       what waits for approval (or: live, off)
//   node tools/art.js live <id>…         shows them in the app
//   node tools/art.js off <id>…          takes them out again
//   node tools/art.js pick <id>…         puts them in "Our picks" (or: unpick)
//   node tools/art.js rows <file.json>   sets the named rows, in order, replacing the ones before:
//     [{ "id": "over-the-bed", "title": "Over the bed", "why": "Wide ones and sets", "tags": ["bedroom"] }]
//     A row takes genres, tags and pieces (IDs, shown first), or sets (lists of 2 to 6 IDs to hang together).
//
// A folder holds piece.json and print-3x4.jpg, print-4x5.jpg and print-2x3.jpg (or .png), whichever it has:
//   { "id": "no-cat", "title": "No", "genres": ["funny", "animals"], "mood": "loud", "tags": ["cat"], "rooms": ["dorm"],
//     "source": "drawn", "credit": null, "prints": { "2x3": "../somewhere/no-cat.png" } }
// "id" and "prints" can be left out. "prints" says where a print file is when it isn't in the folder.

import { readFile, readdir } from 'node:fs/promises';
import { join } from 'node:path';
import { createArt, checkPiece, sizesFor, SHAPES } from '../art.js';
import { checkRows } from '../rows.js';
import sharp from 'sharp';

const [what, ...rest] = process.argv.slice(2);

async function read(folder) {
  const piece = JSON.parse(await readFile(join(folder, 'piece.json'), 'utf8'));
  checkPiece(piece);
  const prints = {};
  for (const name of await readdir(folder)) {
    const [, shape] = /^print-(\dx\d)\.(?:jpe?g|png)$/.exec(name) ?? [];
    if (shape) prints[shape] = await readFile(join(folder, name));
  }
  for (const [shape, path] of Object.entries(piece.prints ?? {})) prints[shape] = await readFile(join(folder, path));
  return { piece, prints };
}

async function online() {
  if (!process.env.ART_BUCKET) throw new Error('Set ART_BUCKET first.');
  const [{ initializeApp }, { getFirestore, FieldValue }, { getStorage }] = await Promise.all([import('firebase-admin/app'), import('firebase-admin/firestore'), import('firebase-admin/storage')]);
  initializeApp({ storageBucket: process.env.ART_BUCKET });
  return createArt({ db: getFirestore(), bucket: getStorage().bucket(), FieldValue, limits: { liked: 0 } });
}

try {
  if (what === 'check') {
    for (const folder of rest) {
      const { piece, prints } = await read(folder);
      const files = {}; let lying = false;
      for (const [shape, bytes] of Object.entries(prints)) {
        const { width, height } = await sharp(bytes).metadata();
        lying = width > height;
        if (!SHAPES[shape]) throw new Error(`${shape} is not a shape we print`);
        files[shape] = { width, height };
      }
      console.log(`${piece.title}: ${sizesFor(files, lying).join(', ') || 'too small for every size'}`);
    }
  } else if (what === 'add') {
    const art = await online();
    for (const folder of rest) { const { piece, prints } = await read(folder); console.log(await art.add(piece, prints)); }
  } else if (what === 'live' || what === 'off') {
    const art = await online();
    for (const id of rest) { await art.setStatus(id, what); console.log(id, what); }
  } else if (what === 'pick' || what === 'unpick') {
    const art = await online();
    for (const id of rest) { await art.setPick(id, what === 'pick'); console.log(id, what); }
  } else if (what === 'rows') {
    const rows = checkRows(JSON.parse(await readFile(rest[0], 'utf8')));
    await (await online()).setRows(rows);
    console.log(`${rows.length} rows set`);
  } else if (what === 'list') {
    console.table(await (await online()).all(rest[0] ?? 'waiting'));
  } else {
    console.log('check, add, list, live, off, pick, unpick or rows. The top of this file says how.');
  }
} catch (error) { console.error(error.message); process.exitCode = 1; }
