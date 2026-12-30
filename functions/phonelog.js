// POST /v1/log: a debug build sends its own log after something failed (v2/Arthouse/PhoneLog.swift).
// Each step becomes a server log line with the same tapId as the server's lines for that tap, so
// one search shows the phone and the server together. Release builds have no code that calls this.
// Phone failures are warnings here, so testing on a phone never sets off the server's error alert.

import { HttpError } from './errors.js';
import { log, tapIdOf, clean } from './log.js';

export const PHONE_LOG_PATH = '/v1/log';
export const MAX_LINES = 400;

const plain = (value, max) => (typeof value === 'string' ? clean(value, max) : null);

// Steps carry a flat list of short facts. Anything else is dropped.
function facts(value) {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return {};
  return Object.fromEntries(Object.entries(value).slice(0, 20)
    .filter(([, v]) => ['string', 'number', 'boolean'].includes(typeof v))
    .map(([k, v]) => [clean(k, 40), typeof v === 'string' ? clean(v, 500) : v]));
}

export function phoneLogRoute(body, { write = log, now = Date.now } = {}) {
  const lines = Array.isArray(body?.lines) ? body.lines : null;
  if (!lines?.length) throw new HttpError(400, 'No log lines');
  const phone = { app: plain(body.app, 40), ios: plain(body.ios, 60), device: plain(body.device, 40) };
  // The phone's clock can be off, so its times are moved by the gap at the moment it sent them.
  const gap = Number.isFinite(body.sentAt) ? now() - body.sentAt : 0;
  let kept = 0;
  for (const line of lines.slice(-MAX_LINES)) {
    if (!line || typeof line !== 'object' || typeof line.step !== 'string') continue;
    const at = new Date(Number.isFinite(line.at) ? line.at + gap : now());
    const failed = line.failed === true;
    write[failed ? 'warn' : 'info'](`phone: ${clean(line.step, 80)}`, {
      source: 'phone', tapId: tapIdOf(line.tap) ?? 'none', ...phone, n: Number.isFinite(line.n) ? line.n : null, facts: facts(line.facts),
      ...(Number.isNaN(at.getTime()) ? {} : { time: at.toISOString() }), // Cloud Logging files the line at this time
    });
    kept += 1;
  }
  return { status: 200, json: { kept } };
}
