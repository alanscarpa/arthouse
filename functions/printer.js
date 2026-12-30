// The print service. Everything that knows Lumaprints is in this file and in the PRINT_CODES
// setting, so changing service later means changing those two.
//
// Docs read on 2026-12-30: api-docs.lumaprints.com (orders, shipments, shipping cost, sandbox, FAQ).

import { KINDS, FRAMES, sizeOf } from './catalog.js';
import { inches } from './photo.js';

const REAL = 'https://us.api.lumaprints.com/api/v1';
const SANDBOX = 'https://us.api-sandbox.lumaprints.com/api/v1'; // takes whole orders, prints nothing

/** A refusal that trying again won't change, like an address the printer doesn't take. */
export class PrintRefused extends Error {
  constructor(message, detail) { super(message); this.detail = detail; }
}

// ---- What to call our products -------------------------------------------------------------

export const codeKey = ({ kind, frame }) => (frame ? `${kind}-${frame}` : kind);
export const CODE_KEYS = KINDS.flatMap((k) => (k.frames.length ? FRAMES.map((frame) => codeKey({ kind: k.id, frame: frame.id })) : [k.id]));

/** PRINT_CODES is one line: "poster=1,canvas=2/3,framed-black=4/5+6". After the slash: the options. */
export function codesFrom(text) {
  const codes = new Map();
  for (const part of String(text ?? '').split(',').map((p) => p.trim()).filter(Boolean)) {
    const [, key, id, options] = /^([a-z-]+)=(\d{1,9})(?:\/(\d{1,6}(?:\+\d{1,6})*))?$/.exec(part) ?? [];
    if (!CODE_KEYS.includes(key) || codes.has(key)) throw new Error(`PRINT_CODES has a part that makes no sense: "${part.slice(0, 40)}"`);
    codes.set(key, { subcategoryId: Number(id), orderItemOptions: options ? options.split('+').map(Number) : [] });
  }
  return codes;
}

// ---- Names and addresses -------------------------------------------------------------------

/** Stripe gives one name; the printer wants two. */
export function splitName(full) {
  const words = String(full ?? '').trim().split(/\s+/).filter(Boolean);
  if (words.length < 2) return { firstName: words[0] ?? '-', lastName: '-' };
  const last = words.pop();
  return { firstName: words.join(' '), lastName: last };
}

const LINE = 35; // what a parcel label takes
/** Long first lines run on into the second one, so nothing of an address is dropped in silence. */
export function splitLines(line1, line2) {
  let one = String(line1 ?? '').trim();
  let two = String(line2 ?? '').trim();
  if (one.length > LINE) {
    const at = one.lastIndexOf(' ', LINE);
    const end = at > 0 ? at : LINE;
    two = `${one.slice(end).trim()}${two ? `, ${two}` : ''}`;
    one = one.slice(0, end).trim();
  }
  if (two.length > LINE) throw new PrintRefused('The address is too long for a parcel label');
  return { addressLine1: one, addressLine2: two };
}

const recipient = ({ name, address }) => ({
  ...splitName(name), ...splitLines(address.line1, address.line2),
  city: address.city, state: address.state, zipCode: address.postal_code, country: address.country,
});

const TRACK = [
  [/dhl/i, 'https://webtrack.dhlecs.com/?trackingnumber='],
  [/usps|postal/i, 'https://tools.usps.com/go/TrackConfirmAction?tLabels='],
  [/fedex/i, 'https://www.fedex.com/fedextrack/?trknbr='],
  [/ups/i, 'https://www.ups.com/track?tracknum='],
];
/** A link people can tap, or null when the carrier or number isn't one we know. */
export function trackingLink(carrier, number) {
  const [, start] = TRACK.find(([who]) => who.test(String(carrier ?? ''))) ?? [];
  return start && /^[A-Za-z0-9]{6,40}$/.test(String(number ?? '')) ? `${start}${number}` : null;
}

// Lumaprints' words for where an order is, in ours. It has no word for "delivered".
const STATUS = { awaitingfulfillment: 'printing', pendingpayment: 'printing', shipped: 'shipped', canceled: 'problem', cancelled: 'problem' };
const plain = (status) => String(status ?? '').toLowerCase().replace(/[^a-z]/g, '');

export function lumaprints({ key, secret, store, codes, live, call = fetch, now = Date.now }) {
  const base = live ? REAL : SANDBOX;
  async function ask(method, path, body) {
    const response = await call(`${base}${path}`, {
      method,
      headers: { Authorization: `Basic ${Buffer.from(`${key}:${secret}`).toString('base64')}`, 'Content-Type': 'application/json' },
      ...(body ? { body: JSON.stringify(body) } : {}),
      signal: AbortSignal.timeout(30_000),
      redirect: 'error',
    });
    const text = await response.text();
    if (!response.ok) {
      const detail = `Lumaprints ${response.status}: ${text.slice(0, 600)}`;
      // 400s are about this order. These are about us or about time, and may pass. "Already there"
      // means an earlier try did arrive: the next round finds it by its number.
      const later = [401, 403, 404, 408, 429].includes(response.status) || /external ?id|duplicate|already/i.test(text) || /billing address|payment method/i.test(text);
      if (response.status >= 400 && response.status < 500 && !later) throw new PrintRefused('The print service refused the order', detail);
      throw Object.assign(new Error('The print service did not take the order'), { detail, code: response.status });
    }
    return text ? JSON.parse(text) : {};
  }

  /** Shipping is most of the cost of a small print, and carriers differ by $15. Take the cheapest. */
  async function cheapest(order, orderItems) {
    try {
      const { shippingMethods } = await ask('POST', '/pricing/shipping', { recipient: order, orderItems });
      const real = (shippingMethods ?? []).filter((m) => m.cost > 0 && m.method && m.method !== 'freight');
      return real.sort((a, b) => a.cost - b.cost)[0]?.method ?? 'default';
    } catch { return 'default'; } // the store's own setting
  }

  return {
    name: 'lumaprints',
    /** False for what has no code yet, so it is never sold. */
    makes: (product) => codes.has(codeKey(product)),
    /** An order sent a moment ago may take minutes to show up here. */
    async find(id) {
      const day = (ms) => new Date(ms).toISOString().slice(0, 10);
      for (let page = 1; page <= 10; page += 1) {
        const query = new URLSearchParams({ storeId: String(store), page: String(page), orderDateStart: day(now() - 3 * 24 * 3600_000), orderDateEnd: day(now() + 24 * 3600_000) });
        let found;
        try { found = await ask('GET', `/orders?${query}`); } catch (error) { if (error.code === 404) return null; throw error; }
        const mine = (found.orders ?? []).find((o) => o.externalId === id && STATUS[plain(o.orderStatus)] !== 'problem');
        if (mine) return String(mine.orderNumber);
        if (page >= (found.totalPages ?? 1)) return null;
      }
      return null;
    },
    async create({ id, items, name, address }) {
      const to = recipient({ name, address });
      const plainItems = items.map((item) => {
        const code = codes.get(codeKey(item));
        if (!code) throw new PrintRefused('No code for this product', codeKey(item));
        if (item.photoUrl.length > 1024) throw new Error('The link to a photo is longer than the printer takes');
        const [width, height] = inches(sizeOf(item.size), item.landscape);
        return { subcategoryId: code.subcategoryId, quantity: 1, width, height, ...(code.orderItemOptions.length ? { orderItemOptions: code.orderItemOptions } : {}) };
      });
      const made = await ask('POST', '/orders', {
        externalId: id, storeId: store, shippingMethod: await cheapest(to, plainItems), productionTime: 'regular', recipient: to,
        orderItems: plainItems.map((item, n) => ({ externalItemId: `${id}-${n}`, ...item, file: { imageUrl: items[n].photoUrl } })),
      });
      if (!made.orderNumber) throw new Error('The print service answered without an order number');
      return String(made.orderNumber);
    },
    async get(printId) {
      const { orderStatus } = await ask('GET', `/orders/${encodeURIComponent(printId)}`);
      const said = typeof orderStatus === 'string' ? orderStatus.slice(0, 40) : null;
      const status = STATUS[plain(orderStatus)] ?? null;
      let tracking = null;
      if (status === 'shipped') {
        const { shipments } = await ask('GET', `/shipments/${encodeURIComponent(printId)}`);
        tracking = trackingLink(shipments?.[0]?.carrier, shipments?.[0]?.trackingNumber);
      }
      return { status, said, tracking, unpaid: plain(orderStatus) === 'pendingpayment' };
    },
  };
}

/** For the first tests, before there is a key: takes every order and prints nothing. */
export function pretend() {
  return {
    name: 'pretend',
    makes: () => true,
    find: async () => null,
    create: async ({ id }) => `pretend-${id}`,
    get: async () => ({ status: 'printing', said: 'pretend', tracking: null, unpaid: false }),
  };
}
