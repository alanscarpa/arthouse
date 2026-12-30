// Puts the photo looks into the app. Needs sign-in to the Firebase project on this computer
// (gcloud auth application-default login) and its bucket in ART_BUCKET.
//
//   node tools/looks.js check <folder>   says what is wrong, touches nothing online
//   node tools/looks.js set <folder>     uploads the sample pictures and puts the menu live
//
// The folder holds menu.json (its parts: look-menu.js) and the .jpg samples it names. It is not in
// this repo, because this repo is public: keep prompts and the list of blocked words out of here.

import { readFile } from 'node:fs/promises';
import { join } from 'node:path';
import sharp from 'sharp';
import { checkMenu } from '../look-menu.js';

const [what, folder] = process.argv.slice(2);
try {
  if (!['check', 'set'].includes(what) || !folder) throw new Error('Use: node tools/looks.js check|set <folder>');
  const raw = await readFile(join(folder, 'menu.json'), 'utf8');
  const menu = checkMenu(JSON.parse(raw));
  const names = [...new Set([...menu.looks.map((l) => l.picture), ...menu.cards.flatMap((c) => [c.before, c.after])].filter(Boolean))];
  const pictures = [];
  for (const name of names) {
    const bytes = await readFile(join(folder, name));
    pictures.push([name, await sharp(bytes).autoOrient().resize(1200, 1200, { fit: 'inside', withoutEnlargement: true }).jpeg({ quality: 82 }).toBuffer()]);
  }
  console.log(`${menu.looks.length} looks, ${menu.cards.length} cards, ${pictures.length} pictures, ${menu.blocked.length} blocked words: fine`);
  if (what === 'set') {
    if (!process.env.ART_BUCKET) throw new Error('Set ART_BUCKET first.');
    const [{ initializeApp }, { getFirestore }, { getStorage }] = await Promise.all([import('firebase-admin/app'), import('firebase-admin/firestore'), import('firebase-admin/storage')]);
    initializeApp({ storageBucket: process.env.ART_BUCKET });
    // Pictures first, so the menu never names one that isn't there.
    for (const [name, bytes] of pictures) await getStorage().bucket().file(`look-menu/${name}`).save(bytes, { resumable: false, contentType: 'image/jpeg', metadata: { cacheControl: 'public, max-age=3600' } });
    await getFirestore().doc('settings/looks').set({ menu: raw, at: new Date() });
    console.log('Live within a minute.');
  }
} catch (error) {
  console.error(error.message);
  process.exit(1);
}
