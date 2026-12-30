// The addresses for photo looks. Their own function, so the key for the maker is open to nothing else.

import { HttpError } from './errors.js';
import { createDoor } from './person.js';
import { MAX_PHOTO } from './looks.js';
import { logFailure, note, tapIdOf, TAP_HEADER } from './log.js';

const MAX_JSON = 32 * 1024;
const ONE = /^\/v1\/looks\/([^/]{1,20})(?:\/(photo|picture|report))?$/;

export function createLooksApi({ looks, link, ...door }) {
  const person = createDoor(door);

  function json(req) {
    if ((req.rawBody?.length ?? 0) > MAX_JSON) throw new HttpError(413, 'That was too much to send.');
    const { body } = req;
    if (!body || typeof body !== 'object' || Array.isArray(body) || Buffer.isBuffer(body)) throw new HttpError(400, 'That didn’t arrive in one piece. Try again.');
    return body;
  }

  async function route(req, res) {
    const { method, path } = req;
    if (method === 'GET' && path === '/health') return res.status(200).json({ ok: true });
    const uid = await person(req);
    const ok = (body, status = 200) => res.status(status).json(body);
    if (path === '/v1/looks') {
      if (method === 'GET') return ok(await looks().menu(uid, link));
      if (method === 'POST') return ok(await looks().ask(uid, json(req), tapIdOf(req.get(TAP_HEADER))), 201);
    }
    const [, id, step] = ONE.exec(path) ?? [];
    if (id) {
      note({ lookId: id.slice(0, 20) });
      if (method === 'GET' && !step) return ok(await looks().one(uid, id));
      if (method === 'DELETE' && !step) return ok(await looks().remove(uid, id));
      if (method === 'POST' && step === 'report') return ok(await looks().report(uid, id, json(req)));
      if (method === 'PUT' && step === 'photo') {
        if (Number(req.get('Content-Length') ?? 0) > MAX_PHOTO || (req.rawBody?.length ?? 0) > MAX_PHOTO) throw new HttpError(413, 'That photo is too big to send.');
        return ok(await looks().make(uid, id, req.rawBody, req.get('X-Arthouse-Device') ?? null));
      }
      if (method === 'GET' && step === 'picture') {
        const bytes = await looks().picture(uid, id);
        res.set('Content-Type', 'image/jpeg');
        return res.status(200).send(bytes);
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
