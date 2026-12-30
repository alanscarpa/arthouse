// One switch for selling, so a test payment can never print and a real payment can never be lost.
//
//   off   nothing can be bought. The app hides its buy button.
//   test  Stripe test keys only. Lumaprints' sandbox, which prints nothing and charges nothing.
//   live  Stripe live keys only. The real Lumaprints: orders are printed and billed.
//
// Any other mix is refused before a customer or a printer is involved. Lumaprints closes accounts
// that send test orders to the real side, so its address follows this switch and nothing else.

import { HttpError } from './errors.js';

export const MODES = ['off', 'test', 'live'];

export function modeOf(selling, stripeKey, printer) {
  const wrong = (detail) => new HttpError(500, 'Something went wrong on our side', { detail });
  if (!MODES.includes(selling)) throw wrong(`SELLING is "${selling}"`);
  if (selling === 'off') return { on: false, live: false };
  const live = selling === 'live';
  const wanted = live ? /^(sk|rk)_live_/ : /^(sk|rk)_test_/;
  if (!wanted.test(stripeKey ?? '')) throw wrong(`SELLING is ${selling}, but the Stripe key is not a ${selling} key`);
  if (!['pretend', 'lumaprints'].includes(printer)) throw wrong(`PRINTER is "${printer}"`);
  if (live && printer !== 'lumaprints') throw wrong('SELLING is live, but no real printer is set');
  return { on: true, live };
}
