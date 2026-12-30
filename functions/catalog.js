// What can be bought. The phone has the same sizes and frames for the preview (v2/Arthouse/Catalog.swift);
// prices are the server's PRICES setting, never the phone's word.
//
// Printed by Gelato: "Premium Wooden Framed Poster with premium semi-glossy paper". Oak or ash,
// 20 mm wide and deep, plexiglass, arrives assembled. Codes read on gelato.com on 2026-12-30.

export const CURRENCY = 'usd';
export const COUNTRIES = ['US'];
export const FRAME_WIDTH_MM = 20;

export const SIZES = [
  { id: '8x10', width: 8, height: 10, code: '200x250-mm-8x10-inch' },
  { id: '11x14', width: 11, height: 14, code: '270x350-mm-11x14-inch' },
  { id: '12x16', width: 12, height: 16, code: '300x400-mm-12x16-inch' },
  { id: '16x20', width: 16, height: 20, code: '400x500-mm-16x20-inch' },
  { id: '18x24', width: 18, height: 24, code: '450x600-mm-18x24-inch' },
  { id: '24x36', width: 24, height: 36, code: '600x900-mm-24x36-inch' },
];

export const FRAMES = [
  { id: 'black', name: 'Black', code: 'black' },
  { id: 'white', name: 'White', code: 'white' },
  { id: 'wood', name: 'Natural wood', code: 'natural-wood' },
];

/** Dots per inch below which a print looks bad enough that we don't sell it. The phone warns well before. */
export const MIN_DPI = 85;

export const sizeOf = (id) => SIZES.find((s) => s.id === id) ?? null;
export const frameOf = (id) => FRAMES.find((f) => f.id === id) ?? null;

export function productCode(size, frame, landscape) {
  return `framed_poster_mounted_premium_${size.code}_${frame.code}_wood_w20xt20-mm_plexiglass_${size.code}_200-gsm-80lb-coated-silk_4-0_${landscape ? 'hor' : 'ver'}`;
}

/** What the customer reads on the payment page and the receipt. */
export const title = (size, frame) => `Your photo, framed: ${size.width} x ${size.height} in, ${frame.name.toLowerCase()}`;

/** PRICES is one line, in cents with US shipping in it: "8x10=1000,12x16=2000". A size without a price isn't sold. */
export function pricesFrom(text) {
  const prices = new Map();
  for (const part of String(text ?? '').split(',').map((p) => p.trim()).filter(Boolean)) {
    const [, id, cents] = /^(\d+x\d+)=(\d{3,6})$/.exec(part) ?? [];
    if (!id || !sizeOf(id) || prices.has(id)) throw new Error(`PRICES has a part that makes no sense: "${part.slice(0, 30)}"`);
    prices.set(id, Number(cents));
  }
  return prices;
}

export const publicCatalog = (prices) => ({
  currency: CURRENCY,
  countries: COUNTRIES,
  minDpi: MIN_DPI,
  sizes: SIZES.filter((s) => prices.has(s.id)).map(({ id, width, height }) => ({ id, width, height, price: prices.get(id) })),
  frames: FRAMES.map(({ id, name }) => ({ id, name })),
});
