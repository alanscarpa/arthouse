// The picture that gets printed. It comes from the phone already cropped to the frame's shape.
// Here it is checked again, measured, and written anew without location or any other hidden data.

import sharp from 'sharp';
import { HttpError } from './errors.js';
import { MIN_DPI } from './catalog.js';

export const MAX_BYTES = 20 * 1024 * 1024;
export const MAX_PIXELS = 60_000_000; // 24x36 at 250 dots per inch is 54 million
const SHAPE_SLACK = 0.015; // how far the picture's shape may be off the frame's

export async function printFile(bytes, size, landscape, { minDpi = MIN_DPI } = {}) {
  if (!Buffer.isBuffer(bytes) || bytes.length === 0) throw new HttpError(400, 'The photo did not arrive. Try again.');
  if (bytes.length > MAX_BYTES) throw new HttpError(413, 'That photo is too big to send.');
  if (bytes[0] !== 0xff || bytes[1] !== 0xd8) throw new HttpError(415, 'That photo could not be read.', { detail: 'not a JPEG' });

  let out;
  try {
    out = await sharp(bytes, { limitInputPixels: MAX_PIXELS, failOn: 'error' })
      .autoOrient()
      .toColourspace('srgb')
      .jpeg({ quality: 95, chromaSubsampling: '4:4:4' }) // sharp leaves out EXIF, and with it the location
      .toBuffer({ resolveWithObject: true });
  } catch (cause) {
    throw new HttpError(415, 'That photo could not be read.', { cause });
  }

  const { width, height } = out.info;
  const [wide, high] = landscape ? [size.height, size.width] : [size.width, size.height];
  if (Math.abs(width / height / (wide / high) - 1) > SHAPE_SLACK) {
    throw new HttpError(422, 'That photo does not fit the frame. Go back and try again.', { reason: 'shape', detail: `${width}x${height} for ${wide}x${high}` });
  }
  const dpi = Math.floor(Math.min(width / wide, height / high));
  if (dpi < minDpi) throw new HttpError(422, 'That photo is too small to print well at this size. Pick a smaller size.', { reason: 'small', detail: `${dpi} dots per inch` });
  return { bytes: out.data, width, height, dpi };
}
