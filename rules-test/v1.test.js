// The rules version 1 of the app runs on until 2.0's server goes online (v1-rules/).
import { test, before, after } from 'node:test';
import { readFileSync } from 'node:fs';
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { doc, getDoc, setDoc, deleteDoc, collection, getDocs, query, orderBy, limit } from 'firebase/firestore';
import { ref, getBytes, uploadBytes, deleteObject, listAll } from 'firebase/storage';

const rules = (file) => readFileSync(new URL(`../v1-rules/${file}`, import.meta.url), 'utf8');
const KINDS = ['framed-prints', 'posters', 'prints', 'wood-wall-art', 'wall-tapestry', 'wall-hangings'];
const JPEG = { contentType: 'image/jpeg' };
let env;
before(async () => {
  env = await initializeTestEnvironment({ projectId: 'demo-arthouse-v1', firestore: { rules: rules('firestore.rules') }, storage: { rules: rules('storage.rules') } });
  await env.withSecurityRulesDisabled(async (admin) => {
    for (const kind of KINDS) await setDoc(doc(admin.firestore(), `${kind}/1`), { popularity: 1 });
    await setDoc(doc(admin.firestore(), 'orders/1'), { uid: 'ann' });
    await uploadBytes(ref(admin.storage(), 'art-images/1.jpg'), new Uint8Array([1]), JPEG);
  });
});
after(() => env.cleanup());

const people = () => ({
  someone: env.authenticatedContext('ann'),
  guest: env.authenticatedContext('guest', { firebase: { sign_in_provider: 'anonymous' } }),
  nobody: env.unauthenticatedContext(),
});

for (const who of ['someone', 'guest', 'nobody']) {
  test(`version 1, ${who}: sees the art only when signed in, and changes nothing`, async () => {
    const db = people()[who].firestore();
    const see = who === 'nobody' ? assertFails : assertSucceeds;
    for (const kind of KINDS) {
      await see(getDocs(query(collection(db, kind), orderBy('popularity'), limit(20))));
      await assertFails(setDoc(doc(db, `${kind}/new`), { popularity: 0 }));
      await assertFails(deleteDoc(doc(db, `${kind}/1`)));
    }
    await assertFails(getDoc(doc(db, 'orders/1')));
    const files = people()[who].storage();
    await assertFails(listAll(ref(files, 'art-images')));
    await assertFails(getBytes(ref(files, 'art-images/1.jpg')));
    await assertFails(uploadBytes(ref(files, 'art-images/1.jpg'), new Uint8Array([1]), JPEG));
    await assertFails(deleteObject(ref(files, 'art-images/1.jpg')));
  });
}
