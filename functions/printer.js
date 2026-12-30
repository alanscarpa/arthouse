// The print service. Everything that knows Gelato is in this file, so changing service later means
// changing this file and the codes in catalog.js.
//
// Docs read on 2026-12-30: dashboard.gelato.com/docs/orders/v4/ (create, get, search) and /docs/webhooks/.

import { createHmac, timingSafeEqual } from 'node:crypto';

const BASE = 'https://order.gelatoapis.com/v4';

/** A refusal that trying again won't change, like an address Gelato doesn't take. */
export class PrintRefused extends Error {
  constructor(message, detail) { super(message); this.detail = detail; }
}

// Gelato's limits: 25 letters for each name, 35 for an address line, 30 for a city.
const cut = (text, max) => String(text ?? '').trim().slice(0, max);

/** Stripe gives one name; Gelato wants two, each at most 25 letters. */
export function splitName(full) {
  const words = String(full ?? '').trim().split(/\s+/).filter(Boolean);
  if (words.length === 0) return { firstName: '-', lastName: '-' };
  if (words.length === 1) return { firstName: cut(words[0], 25), lastName: '-' };
  const last = words.pop();
  return { firstName: cut(words.join(' '), 25), lastName: cut(last, 25) };
}

/** Long first lines run on into the second one, so nothing of an address is dropped in silence. */
export function splitLines(line1, line2) {
  let one = String(line1 ?? '').trim();
  let two = String(line2 ?? '').trim();
  if (one.length > 35) {
    const at = one.lastIndexOf(' ', 35);
    const end = at > 0 ? at : 35;
    two = `${one.slice(end).trim()}${two ? `, ${two}` : ''}`;
    one = one.slice(0, end).trim();
  }
  if (two.length > 35) throw new PrintRefused('The address is too long for the print service');
  return { addressLine1: one, ...(two ? { addressLine2: two } : {}) };
}

export function gelatoOrder({ id, uid, code, photoUrl, name, address, email, live }) {
  return {
    orderType: live ? 'order' : 'draft', // always sent: without it Gelato prints
    orderReferenceId: id,
    customerReferenceId: uid,
    currency: 'USD',
    items: [{ itemReferenceId: `${id}-1`, productUid: code, files: [{ type: 'default', url: photoUrl }], quantity: 1 }],
    shippingAddress: {
      ...splitName(name),
      ...splitLines(address.line1, address.line2),
      city: cut(address.city, 30),
      postCode: cut(address.postal_code, 15),
      state: cut(address.state, 35),
      country: address.country,
      email,
    },
  };
}

// Gelato's words for where an order is, in ours.
const STATUS = {
  created: 'printing', uploading: 'printing', passed: 'printing', in_production: 'printing', printed: 'printing',
  draft: 'printing', pending_approval: 'printing', digitizing: 'printing', pending_personalization: 'problem',
  shipped: 'shipped', in_transit: 'shipped', delivered: 'delivered',
  failed: 'problem', canceled: 'problem', on_hold: 'problem', not_connected: 'problem', returned: 'problem',
};

const httpsOnly = (url) => (typeof url === 'string' && /^https:\/\/[^\s"'<>]{3,500}$/.test(url) ? url : null);

/** What an update from Gelato means for the order. Works for its webhook and for "get order". */
export function readUpdate(body) {
  const status = STATUS[body?.fulfillmentStatus] ?? null;
  const parcel = body?.items?.[0]?.fulfillments?.[0] ?? body?.shipment?.packages?.[0] ?? {};
  return {
    status,
    said: typeof body?.fulfillmentStatus === 'string' ? body.fulfillmentStatus.slice(0, 40) : null,
    tracking: httpsOnly(parcel.trackingUrl),
  };
}

export function signedByGelato(rawBody, header, secret) {
  if (!secret || !rawBody || typeof header !== 'string') return false;
  const wanted = Buffer.from(`sha256=${createHmac('sha256', secret).update(rawBody).digest('hex')}`);
  const got = Buffer.from(header.trim());
  return wanted.length === got.length && timingSafeEqual(wanted, got);
}

export function gelato({ key, live, call = fetch }) {
  async function ask(method, path, body) {
    const response = await call(`${BASE}${path}`, {
      method,
      headers: { 'X-API-KEY': key, 'Content-Type': 'application/json' },
      ...(body ? { body: JSON.stringify(body) } : {}),
      signal: AbortSignal.timeout(30_000),
      redirect: 'error',
    });
    const text = await response.text();
    if (!response.ok) {
      const detail = `Gelato ${response.status}: ${text.slice(0, 600)}`;
      // 400s are about this order. 401, 403, 408 and 429 are about us, and may pass.
      if (response.status >= 400 && response.status < 500 && ![401, 403, 408, 429].includes(response.status)) throw new PrintRefused('The print service refused the order', detail);
      throw Object.assign(new Error('The print service did not take the order'), { detail });
    }
    return text ? JSON.parse(text) : {};
  }
  return {
    name: 'gelato',
    /** Gelato has no guard against the same order sent twice, so look before sending again. */
    async find(id) {
      const { orders } = await ask('POST', '/orders:search', { orderReferenceId: id, limit: 5 });
      return (orders ?? []).find((o) => o.orderReferenceId === id && o.fulfillmentStatus !== 'canceled' && o.fulfillmentStatus !== 'failed')?.id ?? null;
    },
    async create(order) {
      const made = await ask('POST', '/orders', gelatoOrder({ ...order, live }));
      if (!made.id) throw new Error('The print service answered without an order number');
      return made.id;
    },
    async get(printId) { return readUpdate(await ask('GET', `/orders/${encodeURIComponent(printId)}`)); },
  };
}

/** For the first tests, before there is a Gelato key: takes every order and prints nothing. */
export function pretend() {
  return {
    name: 'pretend',
    find: async () => null,
    create: async ({ id }) => `pretend-${id}`,
    get: async () => ({ status: 'printing', said: 'pretend', tracking: null }),
  };
}
