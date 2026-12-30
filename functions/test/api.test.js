// The real addresses over real HTTP, with stand-ins behind them.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import Stripe from 'stripe';
import { createApi } from '../api.js';
import { traced } from '../log.js';
import { shop, jpeg, db, lines, PRICES, one } from './help.js';

const stripe = new Stripe('sk_test_nothing');
const HOOK = 'whsec_test';
const s = shop();
let on = true; let server; let base;
const token = (uid) => `token-for-${uid}-aaaaaaaaaaaa`;

before(async () => {
  const handle = traced('api', createApi({
    parts: () => ({ mode: { on, live: false }, prices: on ? PRICES : undefined, stripe, orders: s.orders }),
    art: () => s.art,
    verifyUser: async (t) => { const [, uid] = /^token-for-(\w+)-/.exec(t) ?? []; if (!uid) throw new Error('made up'); return uid; },
    verifyApp: async (t) => { if (t !== 'real-app') throw new Error('not our app'); },
    requireApp: () => true, stripeSecret: () => HOOK, countPhoneLog: async () => true,
  }));
  // The few things Google's server adds to a request and an answer.
  server = http.createServer((req, res) => {
    const parts = [];
    req.on('data', (p) => parts.push(p)).on('end', () => {
      req.rawBody = Buffer.concat(parts);
      req.path = req.url.split('?')[0];
      req.get = (name) => req.headers[name.toLowerCase()];
      try { req.body = JSON.parse(req.rawBody); } catch { req.body = req.rawBody; }
      res.set = (k, v) => { res.setHeader(k, v); return res; };
      res.status = (c) => { res.statusCode = c; return res; };
      res.type = () => res.set('Content-Type', 'text/html');
      res.send = (b) => res.end(b);
      res.json = (b) => { res.setHeader('Content-Type', 'application/json'); res.end(JSON.stringify(b)); };
      handle(req, res);
    });
  }).listen(0);
  await new Promise((ok) => server.once('listening', ok));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => server.close());

const call = async (method, path, { uid = 'ann', body, headers = {}, app = 'real-app', raw } = {}) => {
  const response = await fetch(base + path, {
    method,
    headers: { ...(uid ? { Authorization: `Bearer ${token(uid)}` } : {}), ...(app ? { 'X-Firebase-AppCheck': app } : {}), ...(body ? { 'Content-Type': 'application/json' } : {}), ...headers },
    body: raw ?? (body ? JSON.stringify(body) : undefined),
  });
  const text = await response.text();
  return { status: response.status, json: text.startsWith('{') ? JSON.parse(text) : null, text, headers: response.headers };
};
const WANT = one();

test('no sign-in, a made-up one, no App Check or a wrong one: 401 everywhere', async () => {
  for (const [method, path] of [['GET', '/v1/catalog'], ['GET', '/v1/orders'], ['POST', '/v1/orders'], ['PUT', '/v1/orders/ABCDEFGHJK/photo/0'], ['GET', '/v1/art'], ['POST', '/v1/liked'], ['POST', '/v1/orders/ABCDEFGHJK/checkout'], ['POST', '/v1/log'], ['GET', '/nothing']]) {
    assert.equal((await call(method, path, { uid: null })).status, 401, path);
    assert.equal((await call(method, path, { uid: null, headers: { Authorization: 'Bearer made-up-token-made-up-token' } })).status, 401, path);
    assert.equal((await call(method, path, { app: null })).status, 401, path);
    assert.equal((await call(method, path, { app: 'fake' })).status, 401, path);
  }
});

test('order, photo, payment page, signed payment, printing, shipped', async () => {
  const made = await call('POST', '/v1/orders', { body: WANT, headers: { 'X-Arthouse-Tap': 'tap-abcdef12' } });
  assert.equal(made.status, 201);
  const { id } = made.json;
  assert.equal((await call('GET', `/v1/orders/${id}`, { uid: 'bea' })).status, 404);
  assert.equal((await call('PUT', `/v1/orders/${id}/photo/0`, { raw: await jpeg(1200, 1600), headers: { 'Content-Type': 'image/jpeg' } })).status, 200);
  const pay = await call('POST', `/v1/orders/${id}/checkout`);
  assert.match(pay.json.url, /^https:\/\/checkout\.stripe\.com\//);

  const session = (await db.doc(`orders/${id}`).get()).get('stripe').session;
  const payload = JSON.stringify({ id: 'evt_1', object: 'event', ...s.paidEvent(id, session) });
  const hook = (header) => call('POST', '/hooks/stripe', { uid: null, app: null, raw: payload, headers: { 'Content-Type': 'application/json', 'Stripe-Signature': header } });
  assert.equal((await hook('t=1,v1=nope')).status, 400);
  assert.equal((await hook(stripe.webhooks.generateTestHeaderString({ payload, secret: 'whsec_wrong' }))).status, 400);
  assert.equal(await s.status(id), 'checkout', 'a forged payment changes nothing');
  assert.equal((await hook(stripe.webhooks.generateTestHeaderString({ payload, secret: HOOK }))).status, 200);
  assert.equal((await call('GET', `/v1/orders/${id}`)).json.status, 'printing');

  await s.orders.printed(id, { status: 'shipped', said: 'Shipped', tracking: 'https://track.test/9' }, `g-${id}`);
  const { json } = await call('GET', '/v1/orders');
  assert.equal(json.orders[0].status, 'shipped');
  assert.equal(json.orders[0].tracking, 'https://track.test/9');
});

test('selling off: the app hears so, and nothing can be ordered', async () => {
  on = false;
  assert.equal((await call('GET', '/v1/catalog')).json.buying, false);
  assert.equal((await call('POST', '/v1/orders', { body: WANT })).status, 503);
  assert.equal((await call('GET', '/v1/orders')).status, 503);
  on = true;
  const { json } = await call('GET', '/v1/catalog');
  assert.equal(json.buying, true);
  assert.deepEqual(json.kinds.map((k) => [k.id, k.sizes.length]), [['poster', 2], ['framed', 4]], 'canvas has no price, so it is not there');
  assert.deepEqual(json.kinds[0].sizes[0], { id: '12x16', width: 12, height: 16, price: 1500, more: 900 });
});

test('art can be looked at while ordering is off, and what people like is counted', async () => {
  const id = await s.piece({ title: 'Seen over HTTP' });
  on = false;
  const { status, json } = await call('GET', '/v1/art');
  on = true;
  assert.equal(status, 200);
  assert.ok(json.art.some((p) => p.id === id && p.genres[0] === 'funny'));
  assert.ok(json.rows.every((r) => r.title && r.pieces.length >= 3));
  assert.equal((await call('POST', '/v1/liked', { body: { hung: [id] } })).status, 200);
  assert.equal((await call('POST', '/v1/liked', { body: { hung: 'x' } })).status, 400);
});

test('odd requests get a plain answer and no inside story', async () => {
  assert.equal((await call('POST', '/v1/orders', { raw: '{broken', headers: { 'Content-Type': 'application/json' } })).status, 400);
  assert.equal((await call('POST', '/v1/orders', { body: [1] })).status, 400);
  assert.equal((await call('GET', '/v1/orders/../../etc')).status, 404);
  assert.equal((await call('DELETE', '/v1/orders/ABCDEFGHJK')).status, 404);
  assert.equal((await call('PUT', '/v1/orders/ABCDEFGHJK/photo/6', { raw: 'x' })).status, 404);
  const sent = await call('POST', '/v1/orders', { body: { ...WANT, note: 'x'.repeat(300_000) } });
  assert.equal(sent.status, 413);
});

test('something breaks: the phone sees a plain line, the log has the reason under the same ID', async () => {
  const real = s.orders.list;
  s.orders.list = async () => { throw new Error('database on fire'); };
  lines.length = 0;
  const got = await call('GET', '/v1/orders', { headers: { 'X-Arthouse-Tap': 'findmyreason' } });
  s.orders.list = real;
  assert.equal(got.status, 500);
  assert.ok(!got.text.includes('fire'));
  const line = lines.map((l) => JSON.parse(l)).find((l) => l.message === 'request failed');
  assert.equal(line.event, 'action_failed');
  assert.match(line.action, /^[a-z][a-z0-9-]*$/);
  assert.equal(line.tapId, 'findmyreason');
  assert.match(line.reason, /database on fire/);
  assert.equal(got.headers.get('x-arthouse-tap'), 'findmyreason');
});

test('the pages after paying are plain and keep nothing', async () => {
  for (const path of ['/paid', '/back']) {
    const got = await call('GET', path, { uid: null, app: null });
    assert.equal(got.status, 200);
    assert.match(got.headers.get('content-security-policy'), /default-src 'none'/);
  }
});

test('a debug phone can send its log, cleaned', async () => {
  lines.length = 0;
  const got = await call('POST', '/v1/log', { body: { app: '2.0 debug', sentAt: Date.now(), lines: [{ n: 1, at: Date.now(), tap: 'tap-abcdef12', step: 'order: refused', failed: true, facts: { said: 'a@b.co sk_test_abcdefgh12345' } }] } });
  assert.equal(got.status, 200);
  const all = lines.join('\n');
  assert.ok(all.includes('phone: order: refused') && all.includes('tap-abcdef12'));
  assert.ok(!all.includes('a@b.co') && !all.includes('sk_test_abcdefgh'));
});
