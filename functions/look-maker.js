// Stands in for the company that makes and checks the pictures (look-fal.js), in tests and while the
// feature is being tried without a key.

import sharp from 'sharp';
import { QUESTIONS } from './look-check.js';

/** Costs nothing and asks nobody: turns the photo into three flat colors. Test and debug only. */
export function pretend() {
  const none = (kind) => Object.fromEntries(QUESTIONS[kind].map((q) => [q, false]));
  return {
    name: 'pretend',
    paint: async ({ photo, width, height }) => ({
      bytes: await sharp(photo).resize(width, height, { fit: 'cover' }).greyscale().median(9).linear(1.4, -30).tint('#ff4f2e').png({ palette: true, colours: 6 }).toBuffer(),
      tokens: null,
    }),
    moderate: async () => [],
    ask: async (kind) => none(kind),
    young: async () => false,
  };
}
