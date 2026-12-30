// An order, from the first tap to the front door.
//
//   new       made, still waiting for one or more photos
//   photo     every picture to print is here and good enough. Art gets here by itself.
//   checkout  the payment page is open
//   paid      money is in, the printer doesn't have it yet
//   printing  the printer has it
//   shipped   the last we hear: the printer doesn't tell us when it arrives
//   problem   paid, but it needs a person. Logged as an error, which emails Alan.
//   expired   never paid. The photo is deleted.
//   refunded
//
// The phone only ever says what it wants. Price, payment and status are decided here.
// Everything outside (database, files, Stripe, printer, clock) is passed in, so tests can stand in.

import { randomBytes } from 'node:crypto';
import { HttpError } from './errors.js';
import { log, why } from './log.js';
import { sizeOf, kindOf, productOf, pricesOf, title, CURRENCY, COUNTRIES } from './catalog.js';
import { printFile, farApart, SAME_PICTURE, LEAST_LOOK_DPI } from './photo.js';
import { ART_SLACK } from './art.js';
import { PrintRefused } from './printer.js';

const HOUR = 3600_000;
const DAY = 24 * HOUR;
export const KEEP_PHOTO_DAYS = 30;
export const KEEP_ADDRESS_DAYS = 180;
export const MOST_ITEMS = 6;
const MOST_UPLOADS = 3; // for each item
const MOST_SENDS = 6;
const SEND_LOCK = 10 * 60_000;
const CHECKOUT_LASTS = 60 * 60; // seconds; Stripe takes 30 minutes to 24 hours
const PUBLIC = new Set(['paid', 'printing', 'shipped', 'problem', 'refunded']);
const CARD_TROUBLE_AFTER = 6 * HOUR; // the printer still waits for our own card to be charged

export const newOrderId = () => {
  const letters = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'; // no 0, O, 1, I or L: people read these aloud
  // 248 is the last multiple of 31 below 256, so every letter is as likely as the next.
  let id = '';
  while (id.length < 10) for (const b of randomBytes(16)) if (b < 248 && id.length < 10) id += letters[b % 31];
  return id;
};
const ORDER_ID = /^[A-HJKMNP-Z2-9]{10}$/;
export const photoPath = (id, n = 0) => `orders/${id}/print-${n}.jpg`;

export function createOrders({ db, bucket, stripe, printer, art, live, prices, urls, tax = false, limits, now = Date.now, FieldValue }) {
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
      id: doc.id, status: o.status, price: o.price, currency: CURRENCY, test: !o.live,
      items: o.items.map(({ kind, size, frame, landscape, price, art: piece, photo, look }) => ({ kind, size, frame, landscape, price, art: piece, look: look ?? false, dpi: photo?.dpi ?? null })),
      tracking: o.print?.tracking ?? null, paidAt: o.paidAt?.toMillis?.() ?? null,
    };
  }

  const dropPhotos = (id) => Promise.all(Array.from({ length: MOST_ITEMS }, (_, n) => bucket.file(photoPath(id, n)).delete({ ignoreNotFound: true })));

  /** Makes the file to print and keeps it with the order. */
  async function keep(id, n, item, bytes, options) {
    const file = await printFile(bytes, sizeOf(item.size), item.landscape, { ...options, ...(item.look ? { least: LEAST_LOOK_DPI } : {}) });
    // What someone hung is what we print. This can only fail if the step that enlarges it is changed.
    if (item.look && await farApart(bytes, file.bytes) > SAME_PICTURE) throw new HttpError(500, 'Something went wrong on our side', { detail: 'the print file is not the picture that was sent' });
    await bucket.file(photoPath(id, n)).save(file.bytes, { resumable: false, contentType: 'image/jpeg', metadata: { cacheControl: 'private, no-store' } });
    return { width: file.width, height: file.height, dpi: file.dpi };
  }

  /**
   * One thing someone wants: `{kind, size, frame}` with `art`, the ID of a piece, or `landscape` for
   * their own photo. `look: true` says looks.js made the picture: it may be enlarged further.
   */
  function wanted(want) {
    const product = productOf(want);
    const own = want?.art == null;
    if (!product || (own ? typeof want.landscape !== 'boolean' : typeof want.art !== 'string' || want.art === '') || ![undefined, own].includes(want.look)) throw new HttpError(400, 'Pick a size and a frame.');
    if (!prices.has(`${product.kind}:${product.size}`) || !printer.makes(product)) throw new HttpError(400, 'We don’t sell that size right now.');
    return { ...product, artId: own ? null : want.art, landscape: own ? want.landscape : null, ...(want.look ? { look: true } : {}) };
  }

  return {
    async create(uid, body, tapId) {
      if (!Array.isArray(body?.items) || body.items.length === 0) throw new HttpError(400, 'Pick a size and a frame.');
      if (body.items.length > MOST_ITEMS) throw new HttpError(400, `One order takes up to ${MOST_ITEMS} prints.`);
      const wants = body.items.map(wanted);
      const each = pricesOf(wants, prices);
      await count(uid, 'orders');
      const id = newOrderId();
      const items = [];
      try {
        for (const [n, { artId, ...want }] of wants.entries()) {
          const item = { ...want, price: each[n], art: null, photo: null };
          if (artId) {
            // A copy of its own, so taking the piece out of the app later doesn't touch this order.
            const piece = await art.toPrint(artId, item.size);
            item.landscape = piece.landscape;
            item.art = { id: artId, title: piece.title };
            item.photo = await keep(id, n, item, piece.bytes, { slack: ART_SLACK });
          }
          items.push(item);
        }
      } catch (error) {
        await dropPhotos(id).catch(() => {}); // there is no order yet that would clean them up later
        throw error;
      }
      await orders.doc(id).create({
        uid, status: items.every((i) => i.photo) ? 'photo' : 'new', live, items, price: each.reduce((a, b) => a + b, 0),
        uploads: 0, sends: 0, tapId: tapId ?? null, createdAt: new Date(now()),
        dropAt: new Date(now() + DAY), // unpaid by then: gone, photos too
      });
      log.info('order made', { orderId: id, items: items.map((i) => `${i.kind} ${i.size}${i.art ? ` ${i.art.id}` : ''}`), live });
      return shown(await orders.doc(id).get());
    },

    /** Someone's own photo for item `n`, counted from 0. */
    async photo(uid, id, n, bytes) {
      const doc = await owned(uid, id);
      const item = doc.get('items')[n];
      if (!item || item.art) throw new HttpError(404, 'We can’t find that order.');
      const open = (o) => { if (!['new', 'photo'].includes(o.get('status'))) throw new HttpError(409, 'This order can’t be changed any more.'); };
      // Counted before the work, and only while the order is still open.
      await db.runTransaction(async (t) => {
        const o = await t.get(doc.ref);
        open(o);
        if (o.get('uploads') >= MOST_UPLOADS * o.get('items').length) throw new HttpError(429, 'That photo was sent too many times. Start again.', { reason: 'limit' });
        t.update(doc.ref, { uploads: o.get('uploads') + 1 });
      });
      const photo = await keep(id, n, item, bytes);
      await db.runTransaction(async (t) => {
        const o = await t.get(doc.ref);
        open(o);
        const items = o.get('items').map((i, at) => (at === n ? { ...i, photo } : i));
        t.update(doc.ref, { items, status: items.every((i) => i.photo) ? 'photo' : 'new' });
      });
      log.info('photo kept', { orderId: id, item: n, ...photo });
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
      const session = await stripe.checkout.sessions.create({
        mode: 'payment',
        origin_context: 'mobile_app',
        allowed_payment_method_types: ['card', 'link'], // card brings Apple Pay. Nothing that settles days later.
        line_items: o.items.map((item) => ({
          quantity: 1,
          price_data: {
            currency: CURRENCY, unit_amount: item.price,
            ...(tax ? { tax_behavior: 'exclusive' } : {}),
            product_data: { name: title(item, item.art?.title), description: `${kindOf(item.kind).about} Shipping included.` },
          },
        })),
        ...(tax ? { automatic_tax: { enabled: true } } : {}),
        shipping_address_collection: { allowed_countries: COUNTRIES },
        ...(o.items.every((i) => i.art) ? {} : { custom_text: { submit: { message: 'By ordering you confirm you have the right to print this picture.' } } }),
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
            ...(usable ? {} : { uncounted: true, trouble: right ? 'no address we can ship to' : 'the payment does not match the order' }),
            stripe: { session: it.id, intent: typeof it.payment_intent === 'string' ? it.payment_intent : null },
            to: to ? { name: to.name ?? '', address: to.address } : null,
            email: it.customer_details?.email ?? null,
            dropAt: FieldValue.delete(),
            photoUntil: new Date(now() + KEEP_PHOTO_DAYS * DAY), addressUntil: new Date(now() + KEEP_ADDRESS_DAYS * DAY),
          });
          // Test orders never count: "Top sellers" has to be true.
          if (usable && live) art.sold(t, o.get('items').flatMap((i) => (i.art ? [i.art.id] : [])));
          return usable ? 'send' : 'stuck';
        });
        // Stuck or not, money came in.
        if (fresh) log.info('money in', { event: 'purchase', orderId: id, value: it.amount_subtotal / 100, currency: 'USD', live });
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
        if (gone) { await dropPhotos(id); log.info('never paid, photo deleted', { orderId: id }); }
        return;
      }

      if (event.type === 'charge.refunded' && it.refunded === true && typeof it.payment_intent === 'string') {
        const found = await orders.where('stripe.intent', '==', it.payment_intent).limit(1).get();
        if (found.empty) return;
        const price = await db.runTransaction(async (t) => {
          const o = await t.get(found.docs[0].ref);
          if (o.get('status') === 'refunded') return null; // Stripe sends the same event more than once
          t.update(o.ref, { status: 'refunded' });
          // An order that never counted as a sale (its payment didn't match) isn't taken off either.
          if (live && !o.get('uncounted')) art.sold(t, o.get('items').flatMap((i) => (i.art ? [i.art.id] : [])), o.get('paidAt').toMillis(), -1);
          return o.get('price');
        });
        if (price !== null) log.info('order refunded', { event: 'refund', orderId: found.docs[0].id, value: price / 100, currency: 'USD', live });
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
          id, name: o.to.name, address: o.to.address,
          items: await Promise.all(o.items.map(async ({ kind, size, frame, landscape }, n) => ({ kind, size, frame, landscape, photoUrl: await urls.photo(photoPath(id, n)) }))),
        });
        await ref.update({ status: 'printing', print: { id: printId, by: printer.name, tracking: null, at: new Date(now()) }, sendingAt: FieldValue.delete() });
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
      const steps = ['printing', 'shipped'];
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
      await each(orders.where('status', '==', 'printing').where('live', '==', live), async (d) => {
        const print = d.get('print');
        if (print.by !== printer.name) return;
        const update = await printer.get(print.id);
        // The customer has paid us, but the printer couldn't charge our card, so nothing is being made.
        if (update.unpaid && now() - print.at.toMillis() > CARD_TROUBLE_AFTER) {
          log.error('the printer is waiting for our card', { alert: 'paid-not-printed', orderId: d.id });
        }
        await this.printed(d.id, update, print.id);
      });
      const today = new Date(now());
      await each(orders.where('dropAt', '<', today), async (d) => {
        await dropPhotos(d.id);
        await d.ref.update({ status: 'expired', dropAt: FieldValue.delete() });
      });
      // An order that still needs a person keeps its photo and address until it is sorted out.
      const open = (d) => ['paid', 'problem'].includes(d.get('status'));
      await each(orders.where('photoUntil', '<', today), async (d) => {
        if (open(d)) return d.ref.update({ photoUntil: new Date(now() + 7 * DAY) });
        await dropPhotos(d.id);
        return d.ref.update({ photoUntil: FieldValue.delete() });
      });
      await each(orders.where('addressUntil', '<', today), async (d) => {
        if (open(d)) return d.ref.update({ addressUntil: new Date(now() + 7 * DAY) });
        return d.ref.update({ to: null, email: null, addressUntil: FieldValue.delete() });
      });
    },
  };
}
