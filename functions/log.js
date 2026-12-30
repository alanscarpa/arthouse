// Every log line on the server goes through here (README, "Logs").
//
//  - Shared ID: the phone gives each tap an ID and sends it as X-Arthouse-Tap. `traced` keeps it for
//    the whole request, so every line written while handling it carries `tapId`. An order keeps the
//    ID of the tap that started it, so the payment's and the printer's lines can be found with it too.
//  - Real reasons: `why` takes an error apart (what it was, what the provider said, what caused it).
//  - Kept out: pictures, tokens, keys, emails, names and addresses. `clean` and `scrub` run on every
//    line just before it is written, so a new log line can't leak by accident.
//
// Writes one line of JSON per entry, which Cloud Logging reads as is. Logging never throws.

import { AsyncLocalStorage } from 'node:async_hooks';
import { randomBytes } from 'node:crypto';

export const TAP_HEADER = 'X-Arthouse-Tap';
export const APP_HEADER = 'X-Arthouse-App';

const request = new AsyncLocalStorage();

export const newTapId = () => randomBytes(6).toString('hex');
export const tapIdOf = (value) => (typeof value === 'string' && /^[a-z0-9-]{8,40}$/.test(value) ? value : null);

// ---- What stays out ------------------------------------------------------------------------

const PATTERNS = [
  [/-----BEGIN [^-]+-----[\s\S]*?(-----END [^-]+-----|$)/g, '[key]'],
  [/data:[\w.+-]+\/[\w.+-]+(;[\w=-]+)*;base64,[A-Za-z0-9+/=_-]*/g, '[picture]'],
  [/\beyJ[\w-]{5,}\.[\w-]+(\.[\w-]*)?/g, '[token]'],
  [/\b(Bearer|Basic|Key)\s+[\w.:~+/=-]{16,}/gi, '$1 [removed]'],
  [/\b(sk|rk|pk|whsec)_[A-Za-z0-9_]{8,}/g, '[key]'], // Stripe
  [/\b[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}:[0-9a-f-]{16,}/gi, '[key]'], // print services
  [/\bcs_(test|live)_[A-Za-z0-9]{10,}/g, '[checkout]'],
  [/\bAIza[\w-]{30,}/g, '[key]'],
  [/(https?:\/\/[^\s?"'<>]+)\?[^\s"'<>]*/g, '$1?[removed]'], // signed links carry their key after the ?
  [/[A-Za-z0-9+/_-]{120,}={0,2}/g, '[long data]'], // base64 of anything
  [/[\w.+-]{1,64}@[\w-]{1,64}(\.[\w-]{1,64})+/g, '[email]'],
];
// Fields that hold one of those things, whatever it looks like.
const HIDDEN = /^(token|id_?token|access_?token|refresh_?token|device_?token|anonymous_?token|authorization|cookie|password|secret|api_?key|private_?key|image|photo|picture|raw|email|name|first_?name|last_?name|phone|address|address_?line_?[12]|line[12]|city|post_?code|postal_?code|zip(_?code)?)$/i;

export function clean(text, max = 500) {
  let out = String(text).slice(0, 20_000);
  for (const [find, put] of PATTERNS) out = out.replace(find, put);
  return out.length > max ? `${out.slice(0, max)}…` : out;
}

export function scrub(value, key = '', depth = 0) {
  if (value === null || value === undefined || typeof value === 'number' || typeof value === 'boolean') return value;
  if (ArrayBuffer.isView(value) || value instanceof ArrayBuffer) return `[${value.byteLength} bytes]`;
  if (HIDDEN.test(key) && typeof value === 'string') return '[removed]';
  if (typeof value === 'string') return clean(value, key === 'stack_trace' ? 4000 : 500);
  if (typeof value === 'bigint') return String(value);
  if (typeof value !== 'object') return undefined;
  if (value instanceof Date) return Number.isNaN(value.getTime()) ? null : value.toISOString();
  if (depth > 5) return '[deep]';
  if (value instanceof Error) return scrub(why(value), '', depth + 1);
  if (Array.isArray(value)) return value.slice(0, 30).map((v) => scrub(v, key, depth + 1));
  return Object.fromEntries(Object.entries(value).slice(0, 40).map(([k, v]) => [k, scrub(v, k, depth + 1)]));
}

// ---- Writing -------------------------------------------------------------------------------

let sink = (severity, line) => (severity === 'ERROR' || severity === 'WARNING' ? console.error(line) : console.log(line));
/** For tests: catch the lines instead of printing them. Returns the old one. */
export function setSink(next) {
  const old = sink;
  sink = next;
  return old;
}

function write(severity, message, fields = {}) {
  try {
    const { message: inner, ...rest } = fields ?? {};
    // `message` is the line's own text. A `message` in the fields would replace it, so it becomes `reason`.
    if (inner !== undefined && rest.reason === undefined) rest.reason = inner;
    const { trace, ...context } = request.getStore() ?? {};
    const entry = { ...scrub({ ...context, ...rest }), severity, message: clean(message) };
    if (trace) entry['logging.googleapis.com/trace'] = trace; // beside Google's own line for the request
    sink(severity, JSON.stringify(entry));
  } catch { /* the order matters more than its log */ }
}

export const log = {
  info: (message, fields) => write('INFO', message, fields),
  warn: (message, fields) => write('WARNING', message, fields),
  error: (message, fields) => write('ERROR', message, fields),
};

// ---- Why something failed ------------------------------------------------------------------

/** The real reason behind an error: its words, the provider's words (`detail`), and what caused it. */
export function why(error) {
  if (!(error instanceof Error)) return { reason: clean(error?.message ?? error) };
  const causes = [];
  for (let c = error.cause; c && causes.length < 4; c = c.cause) {
    causes.push([c.code, c.message ?? String(c), c.detail].filter(Boolean).join(': '));
  }
  const status = error.status ?? 500;
  return {
    reason: error.message,
    status,
    ...(error.reason && error.reason !== error.message ? { kind: error.reason } : {}),
    ...(error.detail ? { detail: error.detail } : {}),
    ...(error.requestId ? { providerRequest: error.requestId } : {}),
    ...(error.checkFailures ? { checkFailures: error.checkFailures } : {}),
    ...(causes.length ? { causes } : {}),
    ...(status >= 500 && error.stack ? { stack_trace: error.stack } : {}),
  };
}

/** One line for a request that didn't work: an error when it's our fault, a warning when it was turned back. */
export function logFailure(error, fields = {}) {
  const status = error?.status ?? 500;
  // The action without the IDs in it, so the same one can be counted.
  const action = String(fields.path ?? '').split('/').filter((part) => /^[a-z][a-z0-9-]*$/.test(part) && part !== 'v1').join('-') || 'request';
  if (status >= 500) log.error('request failed', { event: 'action_failed', action, code: `server ${status}`, ...fields, ...why(error) });
  else log.warn('request turned back', { ...fields, ...why(error) });
}

/** For trouble the customer never sees: `.catch(lost('preview not kept'))` logs why and carries on. */
export const lost = (message, fallback = null) => (error) => {
  log.warn(message, why(error));
  return fallback;
};

// ---- The shared ID -------------------------------------------------------------------------

/** Wraps a request handler: every line it writes carries the tap's ID, and it logs start and end. */
export function traced(fn, handler) {
  return (req, res) => {
    const sent = tapIdOf(req.get(TAP_HEADER));
    const app = req.get(APP_HEADER);
    const [traceId] = (req.get('X-Cloud-Trace-Context') || '').split('/');
    const project = process.env.GCLOUD_PROJECT;
    const context = {
      fn,
      tapId: sent ?? newTapId(), // an old build sends none; its lines still belong together
      ...(app ? { app: app.slice(0, 40) } : {}),
      ...(traceId && project ? { trace: `projects/${project}/traces/${traceId}` } : {}),
    };
    res.set(TAP_HEADER, context.tapId);
    if (req.path === '/health') return handler(req, res);
    const began = Date.now();
    const inContext = (work) => () => request.run(context, work);
    res.on('finish', inContext(() => log.info('request done', { path: req.path, status: res.statusCode, ms: Date.now() - began })));
    res.on('close', inContext(() => {
      if (!res.writableFinished) log.warn('phone hung up before the answer', { path: req.path, ms: Date.now() - began });
    }));
    return request.run(context, () => {
      log.info('request', { method: req.method, path: req.path, sizeKB: Math.round((Number(req.get('Content-Length')) || 0) / 1024) });
      return handler(req, res);
    });
  };
}

/** Adds to what every later line of this request carries, once it's known (the account ID). */
export function note(fields) {
  const context = request.getStore();
  if (context) Object.assign(context, fields);
}
