// An order, from the first tap to the front door.
//
//   new       made, waiting for the photo
//   photo     the photo is here and good enough
//   checkout  the payment page is open
//   paid      money is in, the printer doesn't have it yet
//   printing  the printer has it
//   shipped, delivered
//   problem   paid, but it needs a person. Logged as an error, which emails Alan.
//   expired   never paid. The photo is deleted.
//   refunded
//
// The phone only ever says what it wants. Price, payment and status are decided here.
// Everything outside (database, files, Stripe, printer, clock) is passed in, so tests can stand in.

import { randomBytes } from 'node:crypto';
import { HttpError } from './errors.js';
import { log, why } from './log.js';
import { sizeOf, frameOf, productCode, title, CURRENCY, COUNTRIES } from './catalog.js';
import { printFile } from './photo.js';
import { PrintRefused } from './printer.js';

const HOUR = 3600_000;
const DAY = 24 * HOUR;
export const KEEP_PHOTO_DAYS = 30;
export const KEEP_ADDRESS_DAYS = 180;
const MOST_UPLOADS = 3;
const MOST_SENDS = 6;
const SEND_LOCK = 10 * 60_000;
const CHECKOUT_LASTS = 60 * 60; // seconds; Stripe takes 30 minutes to 24 hours
const PUBLIC = new Set(['paid', 'printing', 'shipped', 'delivered', 'problem', 'refunded']);

export const newOrderId = () => {
  const letters = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'; // no 0, O, 1, I or L: people read these aloud
  // 248 is the last multiple of 31 below 256, so every letter is as likely as the next.
  let id = '';
  while (id.length < 10) for (const b of randomBytes(16)) if (b < 248 && id.length < 10) id += letters[b % 31];
  return id;
};
const ORDER_ID = /^[A-HJKMNP-Z2-9]{10}$/;
export const photoPath = (id) => `orders/${id}/print.jpg`;

export function createOrders({ db, bucket, stripe, printer, live, prices, urls, tax = false, limits, now = Date.now, FieldValue }) {
  const orders = db.collection('orders');
  const day = () => new Date(now()).toISOString().slice(0, 10);

  /** Counts one more of `what` today, or refuses. In a transaction, so two at once can't slip past. */
  async function count(uid, what) {
    const { person, everyone } = limits[what];
    const mine = db.doc(`usage/${uid}_${day()}`);
    const all = db.doc(`usage/app_${day()}`);
    await db.runTransaction(async (t) => {
      const [a, b] = await Promise.all([t.get(mine), t.get(all)]);
      const used = a.get(what) ?? 0;
      const usedByAll = b.get(what) ?? 0;
      if (used >= person) throw new HttpError(429, 'That is a lot for one day. Try again tomorrow.', { reason: 'limit', detail: `${what}: ${used} by this person` });
      if (usedByAll >= everyone) {
        log.error('daily cap reached', { what, usedByAll });
        throw new HttpError(503, 'We can’t take more orders today. Try again tomorrow.', { reason: 'full', detail: `${what}: ${usedByAll} by everyone` });
      }
      const until = new Date(now() + 3 * DAY);
      t.set(mine, { [what]: used + 1, until }, { merge: true });
      t.set(all, { [what]: usedByAll + 1, until }, { merge: true });
    });
  }

  /** The order, only if it is this person's. Someone else's looks the same as one that doesn't exist. */
  async function owned(uid, id) {
    const missing = () => new HttpError(404, 'We can’t find that order.');
    if (typeof id !== 'string' || !ORDER_ID.test(id)) throw missing();
    const doc = await orders.doc(id).get();
    if (!doc.exists || doc.get('uid') !== uid) throw missing();
    return doc;
  }

  function shown(doc) {
    const o = doc.data();
    return {
      id: doc.id, status: o.status, size: o.size, frame: o.frame, landscape: o.landscape, price: o.price, currency: CURRENCY,
      test: !o.live, dpi: o.photo?.dpi ?? null, tracking: o.print?.tracking ?? null, paidAt: o.paidAt?.toMillis?.() ?? null,
    };
  }

  async function dropPhoto(id) {
    await bucket.file(photoPath(id)).delete({ ignoreNotFound: true });
  }

  return {
    async create(uid, body, tapId) {
      const size = sizeOf(body?.size);
      const frame = frameOf(body?.frame);
      if (!size || !frame || typeof body.landscape !== 'boolean') throw new HttpError(400, 'Pick a size and a frame.');
      const price = prices.get(size.id);
      if (!price) throw new HttpError(400, 'We don’t sell that size right now.');
      await count(uid, 'orders');
      const id = newOrderId();
      await orders.doc(id).create({
        uid, status: 'new', live, size: size.id, frame: frame.id, landscape: body.landscape, price,
        uploads: 0, sends: 0, tapId: tapId ?? null, createdAt: new Date(now()),
        dropAt: new Date(now() + DAY), // unpaid by then: gone, photo too
      });
      log.info('order made', { orderId: id, size: size.id, frame: frame.id, live });
      return shown(await orders.doc(id).get());
    },

    async photo(uid, id, bytes) {
      const doc = await owned(uid, id);
      // Counted before the work, and only while the order is still open.
      await db.runTransaction(async (t) => {
        const o = await t.get(doc.ref);
        if (!['new', 'photo'].includes(o.get('status'))) throw new HttpError(409, 'This order can’t be changed any more.');
        if (o.get('uploads') >= MOST_UPLOADS) throw new HttpError(429, 'That photo was sent too many times. Start again.', { reason: 'limit' });
        t.update(doc.ref, { uploads: o.get('uploads') + 1 });
      });
      const file = await printFile(bytes, sizeOf(doc.get('size')), doc.get('landscape'));
      await bucket.file(photoPath(id)).save(file.bytes, { resumable: false, contentType: 'image/jpeg', metadata: { cacheControl: 'private, no-store' } });
      const photo = { width: file.width, height: file.height, dpi: file.dpi };
      await db.runTransaction(async (t) => {
        const o = await t.get(doc.ref);
        if (!['new', 'photo'].includes(o.get('status'))) throw new HttpError(409, 'This order can’t be changed any more.');
        t.update(doc.ref, { status: 'photo', photo });
      });
      log.info('photo kept', { orderId: id, ...photo, sizeKB: Math.round(file.bytes.length / 1024) });
      return shown(await doc.ref.get());
    },

    /** Opens Stripe's payment page. Asked twice, it gives the same page, so nobody pays twice. */
    async checkout(uid, id) {
      const doc = await owned(uid, id);
      const o = doc.data();
      if (o.live !== live) throw new HttpError(409, 'This order can’t be paid any more. Start again.');
      if (o.status === 'checkout') {
        const open = await stripe.checkout.sessions.retrieve(o.stripe.session);
        if (open.status === 'open' && open.url) return { url: open.url };
        throw new HttpError(409, 'This order can’t be paid any more. Start again.');
      }
      if (o.status !== 'photo') throw new HttpError(409, o.status === 'new' ? 'The photo is still missing.' : 'This order can’t be paid any more. Start again.');
      const size = sizeOf(o.size);
      const session = await stripe.checkout.sessions.create({
        mode: 'payment',
        origin_context: 'mobile_app',
        allowed_payment_method_types: ['card', 'link'], // card brings Apple Pay. Nothing that settles days later.
        line_items: [{
          quantity: 1,
          price_data: {
            currency: CURRENCY, unit_amount: o.price,
            ...(tax ? { tax_behavior: 'exclusive' } : {}),
            product_data: { name: title(size, frameOf(o.frame)), description: 'Printed, framed and shipped to you. Arrives ready to hang.' },
          },
        }],
        ...(tax ? { automatic_tax: { enabled: true } } : {}),
        shipping_address_collection: { allowed_countries: COUNTRIES },
        custom_text: { submit: { message: 'By ordering you confirm you have the right to print this picture.' } },
        client_reference_id: id,
        metadata: { orderId: id },
        payment_intent_data: { metadata: { orderId: id }, description: `Arthouse order ${id}` },
        success_url: urls.paid,
        cancel_url: urls.back,
        expires_at: Math.floor(now() / 1000) + CHECKOUT_LASTS,
      });
      if (session.livemode !== live) throw new HttpError(500, 'Something went wrong on our side', { detail: 'Stripe answered in the wrong mode' });
      const won = await db.runTransaction(async (t) => {
        const again = await t.get(doc.ref);
        if (again.get('status') !== 'photo') return false; // a second tap got here first
        t.update(doc.ref, { status: 'checkout', stripe: { session: session.id } });
        return true;
      });
      if (!won) return this.checkout(uid, id); // hands back the page that is already open
      log.info('payment page opened', { orderId: id, price: o.price, live });
      return { url: session.url };
    },

    async list(uid) {
      const found = await orders.where('uid', '==', uid).limit(100).get();
      return found.docs.filter((d) => PUBLIC.has(d.get('status'))).map(shown).sort((a, b) => (b.paidAt ?? 0) - (a.paidAt ?? 0));
    },

    async one(uid, id) { return shown(await owned(uid, id)); },

    /** Stripe says what happened with the money. The signature was checked before this is called. */
    async stripeEvent(event) {
      const it = event.data.object;
      if (event.livemode !== live) { log.warn('Stripe event for the other mode', { type: event.type }); return; }

      if (event.type === 'checkout.session.completed') {
        const id = it.metadata?.orderId;
        if (!id || !ORDER_ID.test(id)) { log.warn('payment without one of our orders', { type: event.type }); return; }
        if (it.payment_status !== 'paid') { log.error('checkout done but not paid', { orderId: id, paymentStatus: it.payment_status }); return; }
        const to = it.collected_information?.shipping_details ?? null;
        const ref = orders.doc(id);
        const fresh = await db.runTransaction(async (t) => {
          const o = await t.get(ref);
          if (!o.exists) throw new Error(`Paid for an order that doesn't exist: ${id}`);
          if (o.get('paidAt')) return false; // Stripe sends the same event more than once
          const right = o.get('status') === 'checkout' && o.get('stripe')?.session === it.id && it.currency === CURRENCY && it.amount_subtotal === o.get('price');
          const usable = right && to?.address && COUNTRIES.includes(to.address.country);
          t.update(ref, {
            status: usable ? 'paid' : 'problem', paidAt: new Date(now()),
            ...(usable ? {} : { trouble: right ? 'no address we can ship to' : 'the payment does not match the order' }),
            stripe: { session: it.id, intent: typeof it.payment_intent === 'string' ? it.payment_intent : null },
            to: to ? { name: to.name ?? '', address: to.address } : null,
            email: it.customer_details?.email ?? null,
            dropAt: FieldValue.delete(),
            photoUntil: new Date(now() + KEEP_PHOTO_DAYS * DAY), addressUntil: new Date(now() + KEEP_ADDRESS_DAYS * DAY),
          });
          return usable ? 'send' : 'stuck';
        });
        if (fresh === 'stuck') log.error('paid order needs a person', { alert: 'paid-not-printed', orderId: id });
        if (fresh === 'send') {
          log.info('order paid', { orderId: id, live });
          await this.send(id).catch((error) => log.warn('will try the printer again', { orderId: id, ...why(error) }));
        }
        return;
      }

      if (event.type === 'checkout.session.expired') {
        const id = it.metadata?.orderId;
        if (!id || !ORDER_ID.test(id)) return;
        const gone = await db.runTransaction(async (t) => {
          const o = await t.get(orders.doc(id));
          if (!o.exists || o.get('status') !== 'checkout') return false;
          t.update(o.ref, { status: 'expired', dropAt: FieldValue.delete() });
          return true;
        });
        if (gone) { await dropPhoto(id); log.info('never paid, photo deleted', { orderId: id }); }
        return;
      }

      if (event.type === 'charge.refunded' && it.refunded === true && typeof it.payment_intent === 'string') {
        const found = await orders.where('stripe.intent', '==', it.payment_intent).limit(1).get();
        if (!found.empty) { await found.docs[0].ref.update({ status: 'refunded' }); log.info('order refunded', { orderId: found.docs[0].id }); }
      }
    },

    /** Hands a paid order to the printer. Safe to call again: it never sends the same order twice. */
    async send(id) {
      const ref = orders.doc(id);
      const o = await db.runTransaction(async (t) => {
        const d = await t.get(ref);
        if (d.get('status') !== 'paid') return null;
        if ((d.get('sendingAt')?.toMillis?.() ?? 0) > now() - SEND_LOCK) return null; // someone else is on it
        if (d.get('live') !== live) return null; // a test order never reaches the live printer
        t.update(ref, { sendingAt: new Date(now()), sends: (d.get('sends') ?? 0) + 1 });
        return { ...d.data(), sends: (d.get('sends') ?? 0) + 1 };
      });
      if (!o) return;
      const stuck = async (trouble, error) => {
        await ref.update({ status: 'problem', trouble, sendingAt: FieldValue.delete() });
        log.error('paid order needs a person', { alert: 'paid-not-printed', orderId: id, ...why(error) });
      };
      try {
        const already = o.sends > 1 ? await printer.find(id) : null;
        const printId = already ?? await printer.create({
          id, uid: o.uid, code: productCode(sizeOf(o.size), frameOf(o.frame), o.landscape), photoUrl: await urls.photo(photoPath(id)),
          name: o.to.name, address: o.to.address, email: o.email,
        });
        await ref.update({ status: 'printing', print: { id: printId, by: printer.name, tracking: null }, sendingAt: FieldValue.delete() });
        log.info('sent to the printer', { orderId: id, by: printer.name, printId, live, already: Boolean(already) });
      } catch (error) {
        if (error instanceof PrintRefused) return stuck('the printer refused it', error);
        if (o.sends >= MOST_SENDS) return stuck(`the printer didn't answer ${o.sends} times`, error);
        await ref.update({ sendingAt: FieldValue.delete() });
        throw error;
      }
    },

    /** The printer says where an order is. `id` is ours. */
    async printed(id, update, printId = null) {
      if (typeof id !== 'string' || !ORDER_ID.test(id) || !update.status) return;
      const ref = orders.doc(id);
      const steps = ['printing', 'shipped', 'delivered'];
      const became = await db.runTransaction(async (t) => {
        const o = await t.get(ref);
        const was = o.get('status');
        if (!o.exists || ![...steps, 'problem'].includes(was) || !o.get('print')?.id) return null;
        if (printId && o.get('print').id !== printId) return null;
        if (steps.includes(update.status) && steps.indexOf(update.status) < steps.indexOf(was)) return null; // late news
        const tracking = update.tracking ?? o.get('print').tracking ?? null;
        if (was === update.status && tracking === (o.get('print').tracking ?? null)) return null;
        t.update(ref, {
          status: update.status, 'print.tracking': tracking,
          ...(update.status === 'problem' ? { trouble: `printer: ${update.said}` } : {}),
        });
        return update.status;
      });
      if (became === 'problem') log.error('paid order needs a person', { alert: 'paid-not-printed', orderId: id, said: update.said });
      else if (became) log.info('order moved on', { orderId: id, status: became });
    },

    /** Every hour: tries the printer again, asks about open orders, and deletes what is past its time. */
    async sweep() {
      const each = async (query, work) => {
        for (const d of (await query.limit(100).get()).docs) {
          await work(d).catch((error) => log.warn('sweep skipped one', { orderId: d.id, ...why(error) }));
        }
      };
      await each(orders.where('status', '==', 'paid'), (d) => this.send(d.id));
      for (const status of ['printing', 'shipped']) {
        await each(orders.where('status', '==', status).where('live', '==', live), async (d) => {
          if (d.get('print').by === printer.name) await this.printed(d.id, await printer.get(d.get('print').id), d.get('print').id);
        });
      }
      const today = new Date(now());
      await each(orders.where('dropAt', '<', today), async (d) => {
        await dropPhoto(d.id);
        await d.ref.update({ status: 'expired', dropAt: FieldValue.delete() });
      });
      // An order that still needs a person keeps its photo and address until it is sorted out.
      const open = (d) => ['paid', 'problem'].includes(d.get('status'));
      await each(orders.where('photoUntil', '<', today), async (d) => {
        if (open(d)) return d.ref.update({ photoUntil: new Date(now() + 7 * DAY) });
        await dropPhoto(d.id);
        return d.ref.update({ photoUntil: FieldValue.delete() });
      });
      await each(orders.where('addressUntil', '<', today), async (d) => {
        if (open(d)) return d.ref.update({ addressUntil: new Date(now() + 7 * DAY) });
        return d.ref.update({ to: null, email: null, addressUntil: FieldValue.delete() });
      });
    },
  };
}
