// Keeps files inside the database, in pieces, for the trial (looks-trial.js). The old app's file
// store has rules of its own that the trial leaves alone; the trial's database is closed.
// Knows only what looks.js asks of a file store.

const PIECE = 900_000; // a document holds a little over a million bytes
const MOST = 9;

export function chunks(db) {
  const parts = (path) => db.collection('files').doc(path.replaceAll('/', '_')).collection('parts');
  const clear = async (path) => {
    const batch = db.batch();
    for (const ref of await parts(path).listDocuments()) batch.delete(ref);
    await batch.commit();
  };
  return {
    name: 'database',
    file: (path) => ({
      async save(bytes) {
        const count = Math.ceil(bytes.length / PIECE);
        if (count > MOST) throw new Error(`A file of ${bytes.length} bytes is too big to keep`);
        await clear(path);
        const batch = db.batch();
        for (let n = 0; n < count; n++) batch.set(parts(path).doc(String(n)), { n, count, bytes: bytes.subarray(n * PIECE, (n + 1) * PIECE) });
        await batch.commit();
      },
      async download() {
        const { docs } = await parts(path).orderBy('n').get();
        if (!docs.length || docs.length !== docs[0].get('count')) throw new Error('no such file');
        return [Buffer.concat(docs.map((d) => d.get('bytes')))];
      },
      delete: () => clear(path),
    }),
  };
}
