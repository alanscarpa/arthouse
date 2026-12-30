// Sets the words on a finished picture: a title, a name, a joke. The maker is told to leave the room
// empty, and the words are drawn here from outlines, so a name is always spelled the way someone
// typed it. No fonts are needed on the server (tools/letters.py makes the outlines).

import { readFileSync } from 'node:fs';
import sharp from 'sharp';

export const FONTS = ['west', 'roman', 'fright', 'tall', 'slab', 'block', 'round', 'narrow'];
export const NAME = '{name}';
export const MOST_NAME = 14;
export const WHO = ['pets', 'people'];

const read = new Map();
function font(name) {
  if (!FONTS.includes(name)) throw new Error(`There is no font "${name}"`);
  if (!read.has(name)) read.set(name, JSON.parse(readFileSync(new URL(`./letters/${name}.json`, import.meta.url), 'utf8')));
  return read.get(name);
}

/** Can every font here draw it? Names are checked with this before anything is made. */
export const canSet = (text) => [...text].every((c) => FONTS.every((f) => [c, c.toUpperCase()].every((l) => [...l].every((one) => one === ' ' || font(f).glyphs[one]))));

/** Which words go on a line: for pets or people, with a name or without. */
export function wordsFor(line, who, name) {
  const pick = (value) => (value && typeof value === 'object' ? value[who] : value);
  const text = (name && pick(line.named)) || pick(line.say);
  return text ? text.replaceAll(NAME, () => name ?? '') : '';
}

/** The outline of a line of text, and the box it fills, in the font's own units. */
function trace(text, face, tracking) {
  let x = 0; let left = Infinity; let right = -Infinity; let top = -Infinity; let bottom = Infinity;
  const parts = [];
  for (const letter of text) {
    const glyph = face.glyphs[letter];
    if (!glyph) throw new Error(`No letter ${letter}`);
    const [wide, path, box] = glyph;
    if (box) {
      parts.push(`<path transform="translate(${x} 0)" d="${path}"/>`);
      left = Math.min(left, x + box[0]); right = Math.max(right, x + box[2]);
      bottom = Math.min(bottom, box[1]); top = Math.max(top, box[3]);
    }
    x += wide + tracking * face.unit;
  }
  return parts.length ? { parts: parts.join(''), left, right, top, bottom } : null;
}

/** One line, as large as its box allows and in the middle of it (or against one side). */
function draw(line, text, width, height) {
  const face = font(line.font);
  const shape = trace(line.upper === false ? text : text.toUpperCase(), face, line.tracking ?? 0);
  if (!shape) return '';
  const [bx, by, bw, bh] = line.box;
  const wide = shape.right - shape.left; const tall = shape.top - shape.bottom;
  const scale = Math.min((bw * width) / wide, (bh * height) / tall);
  const room = bw * width - wide * scale;
  const x = bx * width + (line.align === 'left' ? 0 : line.align === 'right' ? room : room / 2) - shape.left * scale;
  const y = by * height + (bh * height + tall * scale) / 2 + shape.bottom * scale;
  const at = (dx, dy) => `matrix(${scale} 0 ${(line.lean ?? 0) * scale} ${-scale} ${x + dx} ${y + dy})`;
  const cap = tall * scale;
  const out = [];
  if (line.shadow) out.push(`<g transform="${at(cap * 0.06, cap * 0.06)}" fill="${line.shadow}">${shape.parts}</g>`);
  if (line.edge) out.push(`<g transform="${at(0, 0)}" fill="${line.edge}" stroke="${line.edge}" stroke-width="${(cap * 0.12) / scale}" stroke-linejoin="round">${shape.parts}</g>`);
  out.push(`<g transform="${at(0, 0)}" fill="${line.ink}">${shape.parts}</g>`);
  return out.join('');
}

/** A flat strip, or one that fades in from the top (`fade: 'down'`) or the bottom, so words always stand out. */
function strip({ box: [x, y, w, h], fill, fade }, n, width, height) {
  const at = `x="${x * width}" y="${y * height}" width="${w * width}" height="${h * height}"`;
  if (!fade) return `<rect ${at} fill="${fill}"/>`;
  const [from, to] = fade === 'down' ? [1, 0] : [0, 1];
  return `<linearGradient id="s${n}" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${fill}" stop-opacity="${from}"/><stop offset="0.55" stop-color="${fill}" stop-opacity="${fade === 'down' ? 0.75 : 0.8}"/><stop offset="1" stop-color="${fill}" stop-opacity="${to}"/></linearGradient><rect ${at} fill="url(#s${n})"/>`;
}

/** `bytes` with the look's lines set on it. Lines marked `press` sink into the paper like ink. */
export async function setLines(bytes, lines, { who, name, strips = [] }) {
  const { width, height } = await sharp(bytes).metadata();
  const layer = (some, under = '') => {
    const drawn = under + some.map((l) => draw(l, wordsFor(l, who, name), width, height)).join('');
    return drawn && Buffer.from(`<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}">${drawn}</svg>`);
  };
  const layers = [
    { input: layer(lines.filter((l) => l.press)), blend: 'multiply' },
    { input: layer(lines.filter((l) => !l.press), strips.map((s, n) => strip(s, n, width, height)).join('')), blend: 'over' },
  ].filter((l) => l.input);
  return layers.length ? sharp(bytes).composite(layers).png().toBuffer() : bytes;
}
