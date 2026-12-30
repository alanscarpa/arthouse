// Stand-ins for Stripe, the printer and the file store. The database is the real Firestore emulator.
import { initializeApp, getApps } from 'firebase-admin/app';
import { getFirestore, FieldValue } from 'firebase-admin/firestore';
import sharp from 'sharp';
import { createOrders } from '../orders.js';
import { createArt } from '../art.js';
import { pricesFrom } from '../catalog.js';
import { setSink } from '../log.js';

export const PRICES = pricesFrom('poster:12x16=1500/900,poster:18x24=2500,framed:8x10=1000,framed:12x16=2000/1700,framed:18x24=3000,framed:24x36=4000'); // made up for the tests

if (!process.env.FIRESTORE_EMULATOR_HOST) throw new Error('Run with the Firestore emulator (README, "Tests")');
if (!getApps().length) initializeApp({ projectId: 'demo-arthouse' });
export const db = getFirestore();

export const lines = [];
setSink((severity, line) => lines.push(line));

/** One framed photo, the simplest order. */
export const one = (item = {}) => ({ items: [{ kind: 'framed', size: '12x16', frame: 'black', landscape: false, ...item }] });
export const PIECE = { title: 'Nope', genres: ['funny', 'words'], mood: 'loud', rooms: ['dorm'], tags: ['dorm', 'words'], source: 'words' };

/** A real JPEG with a location in it. */
export async function jpeg(width, height) {
  return sharp({ create: { width, height, channels: 3, background: '#7a9' } })
    .jpeg({ quality: 60 })
    .withExif({ IFD0: { Copyright: 'SECRET-EXIF' }, IFD3: { GPSLatitudeRef: 'N', GPSLatitude: '40/1 12/1 34/1' } })
    .toBuffer();
}

/** The file store, in memory. */
export function store() {
  const files = new Map();
  return { files, bucket: {
    name: 'test-bucket',
    file: (path) => ({
      save: async (bytes) => { files.set(path, bytes); },
      delete: async () => { files.delete(path); },
      download: async () => { if (!files.has(path)) throw new Error('no such file'); return [files.get(path)]; },
    }),
  } };
}

export const HOME = { line1: '12 Secret Street', line2: 'Apt 4', city: 'Neptune', state: 'NJ', postal_code: '07753', country: 'US' };

export function shop({ live = false, limits = {}, printer = {}, tax = false } = {}) {
  let clock = Date.now();
  const { files, bucket } = store();
  const art = createArt({ db, bucket, FieldValue, limits: { liked: 3 }, now: () => clock });
  const sessions = new Map();
  const asked = [];
  const stripe = { checkout: { sessions: {
    create: async (body) => {
      asked.push(body);
      const id = `cs_test_${Math.random().toString(36).slice(2)}`;
      const session = { id, url: `https://checkout.stripe.com/c/pay/${id}`, status: 'open', livemode: live, body };
      sessions.set(id, session);
      return session;
    },
    retrieve: async (id) => sessions.get(id),
  } } };
  const sent = [];
  const press = {
    name: 'test', makes: () => true, find: async () => null, get: async () => ({ status: 'printing', said: 'passed', tracking: null, unpaid: false }),
    create: async (order) => { sent.push(order); return `g-${order.id}`; },
    ...printer,
  };
  const orders = createOrders({
    db, bucket, stripe, printer: press, art, live, tax, prices: PRICES, FieldValue,
    limits: { orders: { person: 10, everyone: 1000, ...limits } },
    urls: { paid: 'https://x.test/paid', back: 'https://x.test/back', photo: async (path) => `https://files.test/${path}?sig=SECRET-SIGNATURE` },
    now: () => clock,
  });
  const paidEvent = (id, session, change = {}) => ({
    type: 'checkout.session.completed', livemode: live,
    data: { object: {
      id: session, metadata: { orderId: id }, payment_status: 'paid', currency: 'usd', amount_subtotal: sessions.get(session)?.body.line_items.reduce((sum, l) => sum + l.price_data.unit_amount, 0),
      payment_intent: `pi_${id}`, customer_details: { email: 'secret.buyer@example.com' }, collected_information: { shipping_details: { name: 'Secret Buyer', address: HOME } }, ...change,
    } },
  });
  /** An order up to the payment page. */
  const toCheckout = async (uid, want = one()) => {
    const { id, items } = await orders.create(uid, want, 'tap-12345678');
    for (const [n, item] of items.entries()) if (!item.art) await orders.photo(uid, id, n, await jpeg(...(item.landscape ? [2400, 1800] : [1800, 2400])));
    await orders.checkout(uid, id);
    return { id, session: (await db.doc(`orders/${id}`).get()).get('stripe').session };
  };
  const toPaid = async (uid, want) => {
    const { id, session } = await toCheckout(uid, want);
    await orders.stripeEvent(paidEvent(id, session));
    return { id, session };
  };
  /** A piece of art, live in the app. */
  const piece = async (change = {}, prints) => {
    const id = await art.add({ ...PIECE, ...change }, prints ?? { '3x4': await jpeg(2700, 3600) });
    await art.setStatus(id, 'live');
    return id;
  };
  return { orders, art, piece, files, sessions, asked, sent, paidEvent, toCheckout, toPaid, wait: (ms) => { clock += ms; }, status: async (id) => (await db.doc(`orders/${id}`).get()).get('status'), doc: async (id) => (await db.doc(`orders/${id}`).get()).data() };
}

export const person = () => `u${Math.random().toString(36).slice(2, 10)}`;
export const refused = (status, reason) => (error) => error.status === status && (!reason || error.reason === reason);
