// The company that runs the models that make and check the pictures: fal. The only file that knows it,
// so another one can take its place. `pretend` (look-maker.js) stands in for it without a key.
//
// Which models it uses are settings. The photo goes along inside the request, never as a link, and
// fal is asked to keep neither what we send nor what comes back. fal wants everyone who uses an app
// built on it to be 18, which is what `adult` in the menu is for.

import sharp from 'sharp';
import { HttpError } from './errors.js';
import { Refused, QUESTIONS } from './look-check.js';
import { SHAPE } from './look-who.js';

const SORRY = 'That didn’t work. Try again in a minute.';
const dataUrl = (jpeg) => `data:image/jpeg;base64,${jpeg.toString('base64')}`;
const odd = (detail, cause) => new HttpError(502, SORRY, { detail, cause });

// A checker with a name like "nvidia/nemotron-3-5-super/vision" runs at fal itself. Any other name goes
// through the router there, to whoever offers that model.
const AT_FAL = /^nvidia\//;
const ROUTER = 'openrouter/router/vision';
const NUDITY = 'fal-ai/imageutils/nsfw';
// FLUX.3's maker forbids photos of anyone under 18 in its terms, so no setting can send one there.
const GOOGLE = /^google\/|nano-banana|gemini|imagen/i;
/** Companies that get to see a photo or check it, whose name has to be in the text people say yes to (support at fal, 2026-12-30). */
export const unnamed = (text, models) => ['fal', 'OpenAI', 'Thorn', ...(models.some((m) => GOOGLE.test(m ?? '')) ? ['Google'] : [])].filter((name) => !text.includes(name));
export const isGoogle = (model) => GOOGLE.test(model ?? '');
const NO_KIDS = /^blackforestlabs\/|flux-3/i;
const BARE = 0.1; // from 0 to 1. Our own pictures get about 0.0002, a painted nude 0.67 (tried 2026-12-30).

// What a model needs besides the photo and the prompt. Some would have another model rewrite our prompt first.
// Google's takes a shape and a size by name. 2K is made a little smaller for us; 1K would have to be blown up.
const OWN = [
  [GOOGLE, (avoid, wide) => ({ aspect_ratio: wide ? '4:3' : '3:4', resolution: '2K', safety_tolerance: '2', enable_web_search: false, enable_image_search: false, limit_generations: true })],
  [/^blackforestlabs\/flux-3\/|hunyuan-image/, () => ({ enable_prompt_expansion: false })],
  [/qwen-image-edit/, (avoid) => (avoid ? { negative_prompt: avoid } : {})],
];

/** Two pictures as one, the first on the left, for a checker that looks at one at a time. */
export async function sideBySide(pictures) {
  const HIGH = 1024;
  const parts = await Promise.all(pictures.map((p) => sharp(p).resize({ height: HIGH }).toBuffer({ resolveWithObject: true })));
  let left = 0;
  const placed = parts.map(({ data, info }) => { const at = { input: data, left, top: 0 }; left += info.width + 24; return at; });
  return sharp({ create: { width: left - 24, height: HIGH, channels: 3, background: '#ffffff' } }).composite(placed).jpeg({ quality: 90 }).toBuffer();
}
const nothing = () => sharp({ create: { width: 64, height: 64, channels: 3, background: '#ffffff' } }).jpeg().toBuffer();

/**
 * `imageModel` makes the picture and `more` goes along with it as is (steps, quality).
 * `kidsModel` and `kidsMore` are the same for a photo with somebody under 18 in it. Without them there is no such
 * picture: the terms of some makers forbid those photos, so they never go to `imageModel`.
 * `checkModel` answers the questions. `secondModel` gives the second opinion on words, `youngModel` on age;
 * without them that opinion isn't there, and photos with kids stay closed (look-check.js).
 * `countModel` counts who is in a picture; without it nobody does.
 * `pay(cents, what)` runs before every call and throws when the money is used up (purse.js).
 */
export function fal({ key, imageModel, more = {}, kidsModel = null, kidsMore = {}, checkModel, secondModel = null, youngModel = null, countModel = null, pay = async () => {}, prices = { paint: 1, ask: 1 }, log = () => {}, fetch: get = fetch }) {
  async function call(path, body, seconds) {
    let response;
    try {
      response = await get(`https://fal.run/${path}`, {
        method: 'POST', signal: AbortSignal.timeout(seconds * 1000), redirect: 'error',
        headers: {
          Authorization: `Key ${key}`, 'Content-Type': 'application/json',
          'X-Fal-Store-IO': '0', 'X-Fal-Object-Lifecycle-Preference': '{"expiration_duration_seconds":3600}',
          // One call, one price: no second go on their side, and no other model in its place.
          'X-Fal-No-Retry': '1', 'x-app-fal-disable-fallback': 'true',
        },
        body: JSON.stringify(body),
      });
    } catch (cause) { throw odd(path, cause); }
    const answer = await response.json().catch(() => null);
    log({ path, status: response.status, units: response.headers.get('x-fal-billable-units'), usage: answer?.usage ?? null });
    if (response.ok && answer) return answer;
    const first = Array.isArray(answer?.detail) ? answer.detail[0] : null;
    if (['content_policy_violation', 'no_media_generated'].includes(first?.type)) throw new Refused('made', 'the maker refused');
    throw odd(`${path}: ${response.status} ${first?.type ?? ''} ${first?.msg ?? (typeof answer?.detail === 'string' ? answer.detail : '')}`);
  }

  /** One question, answered in JSON. `shape` says what the answer looks like. */
  async function askFor(model, kind, question, shape, { text, pictures = [] }) {
    await pay(prices.ask, `ask ${kind}`);
    const two = pictures.length > 1;
    const one = AT_FAL.test(model);
    const system_prompt = `${two && one ? 'The first picture is on the left, the second on the right.\n\n' : ''}${question}\n\n${shape}`;
    const prompt = text ? JSON.stringify({ words: text }) : two ? 'The two pictures.' : 'The photo.';
    const answer = one
      ? await call(model, { system_prompt, prompt, image_url: dataUrl(two ? await sideBySide(pictures) : pictures[0] ?? await nothing()), max_tokens: 1000, temperature: 0 }, 45)
      : await call(ROUTER, { model, max_tokens: 2000, system_prompt, prompt, image_urls: pictures.map(dataUrl) }, 45);
    const said = String(answer.output ?? '');
    try { return JSON.parse(said.slice(said.indexOf('{'), said.lastIndexOf('}') + 1)); } catch { throw odd('the checker did not answer in the right shape'); } // without the cause: it quotes the answer
  }

  const askWith = (model, kind, question, about) => askFor(model, kind, question, `Answer with one JSON object and nothing else. Its keys are exactly: ${QUESTIONS[kind].join(', ')}. Every value is true or false.`, about);

  return {
    name: 'fal',
    async paint({ photo, prompt, avoid = null, width, height, kids = false }) {
      const model = kids ? kidsModel : imageModel;
      if (!model) throw odd('no model for photos with kids');
      if (kids && NO_KIDS.test(model)) throw odd('this model must not get photos with kids');
      await pay((kids && prices.kids) || prices.paint, 'paint');
      const answer = await call(model, {
        ...Object.assign({}, ...OWN.filter(([name]) => name.test(model)).map(([, own]) => own(avoid, width > height))),
        ...(kids ? kidsMore : more), prompt, [model.includes('hidream') ? 'reference_image_urls' : 'image_urls']: [dataUrl(photo)],
        ...(isGoogle(model) ? {} : { image_size: { width, height } }), num_images: 1, output_format: 'png', sync_mode: true,
      }, 145);
      // Their own filter doesn't say no: it hands back a black picture.
      if ([answer.has_nsfw_concepts ?? []].flat().some(Boolean)) throw new Refused('made', 'their filter');
      // Asked for in the answer itself (sync_mode). A link would be a copy on their side.
      const [, text] = /^data:image\/\w+;base64,([A-Za-z0-9+/=]+)$/.exec(answer.images?.[0]?.url ?? '') ?? [];
      if (!text) throw odd('no picture in the answer');
      return { bytes: Buffer.from(text, 'base64'), tokens: null };
    },

    /** The second opinion: a model made to spot nudity for pictures, another checker for words. */
    async moderate({ text, picture, question }) {
      if (!secondModel) return [];
      if (picture) {
        await pay(prices.ask, 'nudity');
        const { nsfw_probability: bare } = await call(NUDITY, { image_url: dataUrl(picture) }, 30);
        if (typeof bare !== 'number' || !(bare >= 0 && bare <= 1)) throw odd('no answer about nudity');
        return bare >= BARE ? ['nudity'] : [];
      }
      const said = await askWith(secondModel, 'words', question, { text });
      if (!QUESTIONS.words.every((q) => typeof said[q] === 'boolean')) throw odd('the second checker left parts out');
      return ['sexual', 'undress', 'demeaning', 'hateful', 'violent', 'changesAge'].filter((q) => said[q]);
    },

    ask: (kind, question, about) => askWith(checkModel, kind, question, about),

    /** Who is in the photo, as look-who.js wants it. The answer goes into the prompt and nowhere else. */
    describe: (question, picture) => askFor(checkModel, 'who', question, SHAPE, { pictures: [picture] }),

    /** How many of something a picture shows, by a model that draws a box around each. */
    count: countModel && (async (what, picture) => {
      await pay(prices.count ?? prices.ask, 'count');
      const { objects } = await call(countModel, { prompt: what, image_url: dataUrl(picture), preview: false }, 30);
      const boxes = Array.isArray(objects) ? objects.map((o) => [o?.x_min, o?.y_min, o?.x_max, o?.y_max]) : null;
      if (!boxes?.flat().every(Number.isFinite)) throw odd('no answer about how many');
      // The same one twice is one.
      const size = ([a, b, c, d]) => Math.max(0, c - a) * Math.max(0, d - b);
      const same = (p, q) => { const both = size([Math.max(p[0], q[0]), Math.max(p[1], q[1]), Math.min(p[2], q[2]), Math.min(p[3], q[3])]); return both > 0.7 * (size(p) + size(q) - both); };
      return boxes.filter((box, n) => !boxes.slice(0, n).some((other) => same(box, other))).length;
    }),

    /** Anything but a plain no counts as yes. */
    young: youngModel && (async (question, picture) => {
      await pay(prices.ask, 'age');
      const { output } = await call(youngModel, { prompt: question, image_url: dataUrl(picture), reasoning: false, temperature: 0 }, 30);
      if (typeof output !== 'string' || !output.trim()) throw odd('no answer about age');
      return !/^\W*no\b(?!\W+(way|idea|clear))/i.test(output);
    }),
  };
}
