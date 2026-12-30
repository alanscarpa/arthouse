// The security rules, on the real emulators (README, "Tests").
import { test, before, after } from 'node:test';
import { readFileSync } from 'node:fs';
import { initializeTestEnvironment, assertFails } from '@firebase/rules-unit-testing';
import { doc, getDoc, setDoc, deleteDoc, collection, getDocs, query, where } from 'firebase/firestore';
import { ref, getBytes, uploadBytes, listAll } from 'firebase/storage';

const root = new URL('../', import.meta.url);
let env;
before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-arthouse',
    firestore: { rules: readFileSync(new URL('firestore.rules', root), 'utf8') },
    storage: { rules: readFileSync(new URL('storage.rules', root), 'utf8') },
  });
  await env.withSecurityRulesDisabled(async (admin) => {
    await setDoc(doc(admin.firestore(), 'orders/ABCDEFGHJK'), { uid: 'ann' });
    await setDoc(doc(admin.firestore(), 'usage/ann_2026-12-30'), { orders: 1 });
    await uploadBytes(ref(admin.storage(), 'orders/ABCDEFGHJK/print.jpg'), new Uint8Array([1]), { contentType: 'image/jpeg' });
  });
});
after(() => env.cleanup());

const people = () => ({
  owner: env.authenticatedContext('ann'),
  stranger: env.authenticatedContext('bea'),
  guest: env.authenticatedContext('guest', { firebase: { sign_in_provider: 'anonymous' } }),
  nobody: env.unauthenticatedContext(),
});

for (const who of ['owner', 'stranger', 'guest', 'nobody']) {
  test(`${who}: no order or counter can be read, listed, changed or deleted`, async () => {
    const db = people()[who].firestore();
    for (const path of ['orders/ABCDEFGHJK', 'usage/ann_2026-12-30', 'anything/else']) {
      await assertFails(getDoc(doc(db, path)));
      await assertFails(setDoc(doc(db, path), { price: 1 }));
      await assertFails(deleteDoc(doc(db, path)));
    }
    await assertFails(getDocs(collection(db, 'orders')));
    await assertFails(getDocs(query(collection(db, 'orders'), where('uid', '==', 'ann'))));
  });

  test(`${who}: no photo can be read, listed or uploaded`, async () => {
    const files = people()[who].storage();
    await assertFails(getBytes(ref(files, 'orders/ABCDEFGHJK/print.jpg')));
    await assertFails(uploadBytes(ref(files, 'orders/ABCDEFGHJK/print.jpg'), new Uint8Array([1]), { contentType: 'image/jpeg' }));
    await assertFails(uploadBytes(ref(files, 'mine/new.jpg'), new Uint8Array([1]), { contentType: 'image/jpeg' }));
    await assertFails(listAll(ref(files, 'orders')));
  });
}
