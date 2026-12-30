// What can be bought. The phone has the same kinds, sizes and frames for the preview
// (v2/Arthouse/Catalog.swift); prices are the server's PRICES setting, never the phone's word.
//
// Printed by Lumaprints. Sizes and frames read on lumaprints.com on 2026-12-30.

export const CURRENCY = 'usd';
export const COUNTRIES = ['US'];

export const SIZES = [
  { id: '8x10', width: 8, height: 10 },
  { id: '11x14', width: 11, height: 14 },
  { id: '12x16', width: 12, height: 16 },
  { id: '12x18', width: 12, height: 18 },
  { id: '16x20', width: 16, height: 20 },
  { id: '16x24', width: 16, height: 24 },
  { id: '18x24', width: 18, height: 24 },
  { id: '24x36', width: 24, height: 36 },
];

/** Solid wood, 7/8 inch wide and deep. */
export const FRAMES = [
  { id: 'black', name: 'Black' },
  { id: 'white', name: 'White' },
  { id: 'oak', name: 'Oak' },
];

export const KINDS = [
  { id: 'poster', name: 'Poster', frames: [], about: 'Printed on matte art paper. Comes without a frame.' },
  { id: 'canvas', name: 'Canvas', frames: [], about: 'Stretched over wood, 3/4 inch deep. Arrives ready to hang.' },
  { id: 'framed', name: 'Framed', frames: FRAMES.map((f) => f.id), about: 'Printed and framed in solid wood. Arrives ready to hang.' },
];

/** Dots per inch below which a print looks bad enough that we don't sell it. The phone warns well before. */
export const MIN_DPI = 85;

export const sizeOf = (id) => SIZES.find((s) => s.id === id) ?? null;
export const frameOf = (id) => FRAMES.find((f) => f.id === id) ?? null;
export const kindOf = (id) => KINDS.find((k) => k.id === id) ?? null;

/** `{kind, size, frame}` if that is something we make, or null. Only framed prints have a frame. */
export function productOf(want) {
  const kind = kindOf(want?.kind);
  const size = sizeOf(want?.size);
  if (!kind || !size) return null;
  if (kind.frames.length === 0) return want.frame == null ? { kind: kind.id, size: size.id, frame: null } : null;
  return kind.frames.includes(want.frame) ? { kind: kind.id, size: size.id, frame: want.frame } : null;
}

/** What the customer reads on the payment page and the receipt. */
export function title({ kind, size, frame }, artTitle = null) {
  const { width, height } = sizeOf(size);
  const what = kind === 'framed' ? `framed print, ${frameOf(frame).name.toLowerCase()}` : kindOf(kind).name.toLowerCase();
  return `${artTitle ? `“${artTitle}”` : 'Your photo'}: ${width} x ${height} in ${what}`;
}

/**
 * PRICES is one line, in cents with US shipping in it: "poster:12x16=1000/800,framed:12x16=2000".
 * The number after the slash is what it costs as a second or later print in one order, where most of
 * the shipping is already paid. What has no price isn't sold.
 */
export function pricesFrom(text) {
  const prices = new Map();
  for (const part of String(text ?? '').split(',').map((p) => p.trim()).filter(Boolean)) {
    const [, kind, size, cents, more] = /^([a-z]+):(\d+x\d+)=(\d{3,6})(?:\/(\d{3,6}))?$/.exec(part) ?? [];
    const key = `${kind}:${size}`;
    if (!kindOf(kind) || !sizeOf(size) || prices.has(key) || Number(more ?? 0) > Number(cents)) throw new Error(`PRICES has a part that makes no sense: "${part.slice(0, 40)}"`);
    prices.set(key, { price: Number(cents), more: Number(more ?? cents) });
  }
  return prices;
}

/** The price of each print in one order: the dearest at its full price, the others at their lower one. */
export function pricesOf(products, prices) {
  const each = products.map(({ kind, size }) => prices.get(`${kind}:${size}`));
  const first = each.findIndex((p) => p.price === Math.max(...each.map((q) => q.price)));
  return each.map((p, n) => (n === first ? p.price : p.more));
}

export const publicCatalog = (prices) => ({
  currency: CURRENCY,
  countries: COUNTRIES,
  minDpi: MIN_DPI,
  kinds: KINDS.map((kind) => ({
    id: kind.id, name: kind.name, about: kind.about, frames: kind.frames,
    sizes: SIZES.filter((s) => prices.has(`${kind.id}:${s.id}`)).map(({ id, width, height }) => ({ id, width, height, ...prices.get(`${kind.id}:${id}`) })),
  })).filter((kind) => kind.sizes.length > 0),
  frames: FRAMES,
});
