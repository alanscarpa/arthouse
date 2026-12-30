// One switch for selling, so a test payment can never print and a real payment can never be lost.
//
//   off   nothing can be bought. The app hides its buy button.
//   test  Stripe test keys only. Gelato gets drafts, which are not printed and cost nothing.
//   live  Stripe live keys only. Gelato gets real orders, which are printed and billed.
//
// Any other mix is refused before a customer or a printer is involved.

import { HttpError } from './errors.js';

export const MODES = ['off', 'test', 'live'];

export function modeOf(selling, stripeKey, printer) {
  if (!MODES.includes(selling)) throw new HttpError(500, 'Something went wrong on our side', { detail: `SELLING is "${selling}"` });
  if (selling === 'off') return { on: false, live: false };
  const live = selling === 'live';
  const wanted = live ? /^(sk|rk)_live_/ : /^(sk|rk)_test_/;
  if (!wanted.test(stripeKey ?? '')) throw new HttpError(500, 'Something went wrong on our side', { detail: `SELLING is ${selling}, but the Stripe key is not a ${selling} key` });
  if (live && printer !== 'gelato') throw new HttpError(500, 'Something went wrong on our side', { detail: 'SELLING is live, but no real printer is set' });
  return { on: true, live };
}
