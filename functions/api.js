// The addresses the phone, Stripe and Gelato call. No Firebase in here, so tests can call it as is.

import { HttpError } from './errors.js';
import { publicCatalog } from './catalog.js';
import { signedByGelato, readUpdate } from './printer.js';
import { MAX_BYTES } from './photo.js';
import { logFailure, note, tapIdOf, TAP_HEADER } from './log.js';
import { phoneLogRoute, PHONE_LOG_PATH } from './phonelog.js';

const MAX_JSON = 256 * 1024;
const ORDER = /^\/v1\/orders\/([^/]{1,20})(\/photo|\/checkout)?$/;

const page = (title, words) => `<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${title}</title>
<style>body{font:17px/1.5 -apple-system,system-ui,sans-serif;margin:0;min-height:90vh;display:grid;place-content:center;text-align:center;padding:24px;color:#1c1c1e;background:#fff}h1{font-size:26px;margin:0 0 8px}p{margin:0;color:#555}
@media(prefers-color-scheme:dark){body{background:#111;color:#f2f2f2}p{color:#aaa}}</style><h1>${title}</h1><p>${words}</p></html>`;
const PAGES = {
  '/paid': page('Thank you', 'Your order is in. Close this page to go back to Arthouse.'),
  '/back': page('Nothing was charged', 'Close this page to go back to Arthouse.'),
};

export function createApi({ parts, verifyUser, verifyApp, requireApp, stripeSecret, gelatoSecret, countPhoneLog }) {
  async function person(req) {
    if (requireApp()) {
      const token = req.get('X-Firebase-AppCheck');
      if (!token) throw new HttpError(401, 'Update Arthouse and try again.', { reason: 'no-app-check' });
      try { await verifyApp(token); } catch (cause) { throw new HttpError(401, 'Update Arthouse and try again.', { reason: 'bad-app-check', cause }); }
    }
    const [, token] = /^Bearer ([\w.-]{20,4000})$/.exec(req.get('Authorization') ?? '') ?? [];
    if (!token) throw new HttpError(401, 'Close Arthouse and open it again.', { reason: 'no-sign-in' });
    let uid;
    try { uid = await verifyUser(token); } catch (cause) { throw new HttpError(401, 'Close Arthouse and open it again.', { reason: 'bad-sign-in', cause }); }
    note({ uid });
    return uid;
  }

  const shop = () => {
    const p = parts();
    if (!p.mode.on) throw new HttpError(503, 'Ordering is closed right now.', { reason: 'off' });
    return p;
  };

  function json(req) {
    if ((req.rawBody?.length ?? 0) > MAX_JSON) throw new HttpError(413, 'That was too much to send.');
    const body = req.body;
    if (!body || typeof body !== 'object' || Array.isArray(body) || Buffer.isBuffer(body)) throw new HttpError(400, 'That didn’t arrive in one piece. Try again.');
    return body;
  }

  async function route(req, res) {
    const { method, path } = req;
    if (method === 'GET' && path === '/health') return res.status(200).json({ ok: true });
    if (method === 'GET' && Object.hasOwn(PAGES, path)) {
      res.set('Content-Security-Policy', "default-src 'none'; style-src 'unsafe-inline'");
      return res.status(200).type('html').send(PAGES[path]);
    }

    if (method === 'POST' && path === '/hooks/stripe') {
      const { stripe, orders } = shop();
      let event;
      try {
        event = stripe.webhooks.constructEvent(req.rawBody, req.get('Stripe-Signature') ?? '', stripeSecret());
      } catch (cause) {
        throw new HttpError(400, 'Not signed by Stripe', { reason: 'bad-signature', cause });
      }
      note({ stripeEvent: event.id });
      await orders.stripeEvent(event);
      return res.status(200).json({ ok: true });
    }

    if (method === 'POST' && path === '/hooks/gelato') {
      const { orders } = shop();
      if (!signedByGelato(req.rawBody, req.get('X-Gelato-Signature'), gelatoSecret())) throw new HttpError(401, 'Not signed by Gelato', { reason: 'bad-signature' });
      const body = json(req);
      if (body.event === 'order_status_updated') await orders.printed(body.orderReferenceId, readUpdate(body), body.orderId);
      return res.status(200).json({ ok: true });
    }

    const uid = await person(req);

    if (method === 'POST' && path === PHONE_LOG_PATH) {
      if ((req.rawBody?.length ?? 0) > 2 * MAX_JSON) throw new HttpError(413, 'That was too much to send.');
      if (!(await countPhoneLog())) throw new HttpError(429, 'Enough logs for today', { reason: 'limit' });
      const answer = phoneLogRoute(req.body);
      return res.status(answer.status).json(answer.json);
    }

    // What is for sale, and whether anything is. The app hides its buy button when `buying` is false.
    if (method === 'GET' && path === '/v1/catalog') {
      const { mode, prices } = parts();
      const buying = mode.on && prices.size > 0;
      return res.status(200).json({ buying, test: buying && !mode.live, ...publicCatalog(prices ?? new Map()) });
    }

    const { orders } = shop();
    if (path === '/v1/orders') {
      if (method === 'GET') return res.status(200).json({ orders: await orders.list(uid) });
      if (method === 'POST') return res.status(201).json(await orders.create(uid, json(req), tapIdOf(req.get(TAP_HEADER))));
    }
    const [, id, step] = ORDER.exec(path) ?? [];
    if (id) {
      note({ orderId: id.slice(0, 20) });
      if (method === 'GET' && !step) return res.status(200).json(await orders.one(uid, id));
      if (method === 'POST' && step === '/checkout') return res.status(200).json(await orders.checkout(uid, id));
      if (method === 'PUT' && step === '/photo') {
        if (Number(req.get('Content-Length') ?? 0) > MAX_BYTES || (req.rawBody?.length ?? 0) > MAX_BYTES) throw new HttpError(413, 'That photo is too big to send.');
        return res.status(200).json(await orders.photo(uid, id, req.rawBody));
      }
    }
    throw new HttpError(404, 'There is nothing here.');
  }

  return async (req, res) => {
    res.set('Cache-Control', 'no-store');
    res.set('X-Content-Type-Options', 'nosniff');
    try {
      await route(req, res);
    } catch (error) {
      logFailure(error, { path: req.path });
      const known = error instanceof HttpError;
      if (!res.headersSent) res.status(known ? error.status : 500).json({ error: known ? error.message : 'Something went wrong on our side. Try again in a minute.', ...(known && error.reason ? { reason: error.reason } : {}) });
    }
  };
}
