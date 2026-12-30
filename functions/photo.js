// The picture that gets printed. It is checked, measured, cut to the exact size the printer wants
// and written anew without location or any other hidden data. The printer refuses a picture whose
// shape is more than 1% off, and asks for 200 dots per inch, so smaller ones are enlarged here.

import sharp from 'sharp';
import { HttpError } from './errors.js';
import { MIN_DPI } from './catalog.js';

export const MAX_BYTES = 20 * 1024 * 1024;
export const MAX_PIXELS = 60_000_000; // 24x36 at 250 dots per inch is 54 million
const SHAPE_SLACK = 0.015; // how far a photo's shape may be off the size it was cut for
const LEAST_PRINT_DPI = 200;
const MOST_PRINT_DPI = 300;

/** Inches across and down. */
export const inches = (size, landscape) => (landscape ? [size.height, size.width] : [size.width, size.height]);

/** `slack` is how much of the shape may be cut away. Art is allowed a little more than a cut photo. */
export async function printFile(bytes, size, landscape, { slack = SHAPE_SLACK, kinds = ['jpeg'] } = {}) {
  if (!Buffer.isBuffer(bytes) || bytes.length === 0) throw new HttpError(400, 'The photo did not arrive. Try again.');
  const unreadable = (extra) => new HttpError(415, 'That photo could not be read.', extra);

  let image; let facts;
  try {
    image = sharp(bytes, { limitInputPixels: MAX_PIXELS, failOn: 'error' });
    facts = await image.metadata();
  } catch (cause) { throw unreadable({ cause }); }
  if (!kinds.includes(facts.format)) throw unreadable({ detail: `a ${facts.format}` });

  const { width, height } = facts.autoOrient; // the way it is meant to be seen
  const [wide, high] = inches(size, landscape);
  if (Math.abs(width / height / (wide / high) - 1) > slack) {
    throw new HttpError(422, 'That photo does not fit this size. Go back and try again.', { reason: 'shape', detail: `${width}x${height} for ${wide}x${high}` });
  }
  const dpi = Math.floor(Math.min(width / wide, height / high));
  if (dpi < MIN_DPI) throw new HttpError(422, 'That photo is too small to print well at this size. Pick a smaller size.', { reason: 'small', detail: `${dpi} dots per inch` });

  const most = Math.min(MOST_PRINT_DPI, Math.floor(Math.sqrt(MAX_PIXELS / (wide * high))));
  const out = Math.min(Math.max(dpi, LEAST_PRINT_DPI), most);
  try {
    const file = await image
      .autoOrient()
      .resize(wide * out, high * out, { fit: 'cover' })
      .flatten({ background: '#ffffff' })
      .toColourspace('srgb')
      .jpeg({ quality: 93, chromaSubsampling: '4:4:4' }) // sharp leaves out EXIF, and with it the location
      .toBuffer();
    return { bytes: file, width: wide * out, height: high * out, dpi };
  } catch (cause) { throw unreadable({ cause }); }
}
