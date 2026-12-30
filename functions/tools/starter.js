// Puts pieces into the app itself, so it has art before the server does. Reads the same folders as art.js:
//   node tools/starter.js <folder with one folder for each piece> <rows.json>
// Writes v2/Arthouse/Starter/. Run it again after changing a piece.

import { mkdir, readdir, readFile, rm, writeFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import sharp from 'sharp';
import { checkPiece, colorsOf, sizesFor } from '../art.js';
import { checkRows, rowsOf } from '../rows.js';

const [from, rowsFile] = process.argv.slice(2);
const to = join(dirname(fileURLToPath(import.meta.url)), '../../v2/Arthouse/Starter');
await rm(to, { recursive: true, force: true });
await mkdir(to, { recursive: true });
const none = { hung: new Map(), sold: new Map(), fresh: new Map(), people: 0 };

const art = await Promise.all((await readdir(from, { withFileTypes: true })).filter((d) => d.isDirectory()).map(async ({ name }) => {
  const piece = JSON.parse(await readFile(join(from, name, 'piece.json'), 'utf8'));
  checkPiece(piece);
  const files = {};
  for (const [shape, path] of Object.entries(piece.prints)) { const { width, height } = await sharp(join(from, name, path), { limitInputPixels: false }).metadata(); files[shape] = { width, height }; }
  const look = join(from, name, piece.prints['3x4'] ?? piece.preview); // the shape most sizes have
  const view = await sharp(look).resize(1400, 1400, { fit: 'inside' }).jpeg({ quality: 78, mozjpeg: true }).toBuffer({ resolveWithObject: true });
  await writeFile(join(to, `${piece.id}.jpg`), view.data);
  await sharp(look, { limitInputPixels: false }).resize(2400, 2400, { fit: 'inside' }).jpeg({ quality: 70, mozjpeg: true }).toFile(join(to, `${piece.id}-big.jpg`)); // full screen
  const landscape = view.info.width > view.info.height;
  return {
    id: piece.id, title: piece.title, genres: piece.genres, mood: piece.mood, tags: piece.tags, rooms: piece.rooms, source: piece.source,
    colors: await colorsOf(await readFile(look)), credit: piece.credit ?? null, pick: piece.pick === true, landscape, sizes: sizesFor(files, landscape),
    width: view.info.width, height: view.info.height, view: `${piece.id}.jpg`, thumb: `${piece.id}.jpg`, big: `${piece.id}-big.jpg`, addedAt: Date.parse('2026-12-30'), week: 0,
  };
}));
art.sort((a, b) => (a.id < b.id ? -1 : 1));
await writeFile(join(to, 'starter.json'), `${JSON.stringify({ art, rows: rowsOf(art, checkRows(JSON.parse(await readFile(rowsFile, 'utf8'))), none, {}) }, null, 1)}\n`);
console.log(`${art.length} pieces`);
