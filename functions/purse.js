// A fixed amount of money that never fills up again. Every paid call takes its price out first, in
// one go with the check, so calls at the same time can't slip past the end. Prices are set above the
// real ones, and nothing is given back when a call fails: it may run out early, never late.

import { HttpError } from './errors.js';
import { log } from './log.js';

const cents = (n) => Number.isInteger(n) && n >= 0;

export function createPurse({ db, most }) {
  if (!cents(most)) throw new Error('A purse needs a number of cents');
  const ref = db.doc('spent/looks');
  return async function pay(price, what) {
    if (!cents(price) || price === 0) throw new Error(`No price for ${what}`);
    await db.runTransaction(async (t) => {
      const doc = await t.get(ref);
      const spent = doc.exists ? doc.get('cents') : 0;
      if (!cents(spent)) throw new Error('The count of money spent can’t be read, so nothing more is spent');
      if (spent + price > most) {
        log.error('the money for photo looks is used up', { alert: 'looks-cap', spent, most });
        throw new HttpError(503, 'The test money is used up, so no more looks for now.', { reason: 'full' });
      }
      t.set(ref, { cents: spent + price, calls: (doc.get('calls') ?? 0) + 1, at: new Date() });
    });
  };
}
