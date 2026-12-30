// The company that makes and checks the pictures: OpenAI, called straight, with nothing in between.
// This is the only file that knows it, so another one can take its place. `pretend` stands in for
// it in tests and while the feature is being tried without a key.

import { createHash } from 'node:crypto';
import sharp from 'sharp';
import { HttpError } from './errors.js';
import { Refused, QUESTIONS } from './look-check.js';

const BASE = 'https://api.openai.com/v1';
const dataUrl = (jpeg) => `data:image/jpeg;base64,${jpeg.toString('base64')}`;
/** Tells the company's own abuse checks which calls belong together, without saying who it is. */
export const nameless = (uid) => createHash('sha256').update(`arthouse:${uid}`).digest('hex').slice(0, 40);

export function openai({ key, imageModel, quality, checkModel, fetch: get = fetch }) {
  async function call(path, body, seconds) {
    const form = body instanceof FormData;
    let response;
    try {
      response = await get(`${BASE}/${path}`, {
        method: 'POST', signal: AbortSignal.timeout(seconds * 1000),
        headers: { Authorization: `Bearer ${key}`, ...(form ? {} : { 'Content-Type': 'application/json' }) },
        body: form ? body : JSON.stringify(body),
      });
    } catch (cause) { throw new HttpError(502, 'That didn’t work. Try again in a minute.', { cause, detail: path }); }
    const answer = await response.json().catch(() => null);
    if (response.ok && answer) return answer;
    // Never retried here: each call costs money, and the person can try again.
    const { code, message } = answer?.error ?? {};
    if (response.status === 400 && /moderation|safety|policy/i.test(`${code} ${message}`)) throw new Refused('made', `the maker refused: ${code}`);
    throw new HttpError(502, 'That didn’t work. Try again in a minute.', { detail: `${path}: ${response.status} ${code ?? ''} ${message ?? ''}` });
  }

  return {
    name: 'openai',
    async paint({ photo, prompt, width, height, uid }) {
      const form = new FormData();
      form.set('model', imageModel);
      form.set('image[]', new Blob([photo], { type: 'image/jpeg' }), 'photo.jpg');
      form.set('prompt', prompt);
      form.set('size', `${width}x${height}`);
      form.set('quality', quality);
      form.set('output_format', 'png');
      form.set('n', '1');
      form.set('safety_identifier', nameless(uid));
      const answer = await call('images/edits', form, 110);
      const text = answer.data?.[0]?.b64_json;
      if (typeof text !== 'string') throw new HttpError(502, 'That didn’t work. Try again in a minute.', { detail: 'no picture in the answer' });
      return { bytes: Buffer.from(text, 'base64'), tokens: answer.usage ?? null };
    },
    async moderate({ text, picture }) {
      const input = [...(text ? [{ type: 'text', text }] : []), ...(picture ? [{ type: 'image_url', image_url: { url: dataUrl(picture) } }] : [])];
      const answer = await call('moderations', { model: 'omni-moderation-latest', input }, 20);
      const categories = answer.results?.[0]?.categories;
      if (!categories) throw new HttpError(502, 'That didn’t work. Try again in a minute.', { detail: 'no moderation result' });
      return Object.keys(categories).filter((c) => categories[c]);
    },
    async ask(kind, question, { text, pictures = [] }) {
      const answer = await call('responses', {
        model: checkModel, store: false, max_output_tokens: 1000,
        input: [
          { role: 'developer', content: question },
          { role: 'user', content: [...(text ? [{ type: 'input_text', text: JSON.stringify({ words: text }) }] : []), ...pictures.map((p) => ({ type: 'input_image', image_url: dataUrl(p) }))] },
        ],
        text: { format: { type: 'json_schema', name: `about_${kind}`, strict: true, schema: { type: 'object', additionalProperties: false, required: QUESTIONS[kind], properties: Object.fromEntries(QUESTIONS[kind].map((q) => [q, { type: 'boolean' }])) } } },
      }, 40);
      const said = (answer.output ?? []).flatMap((o) => o.content ?? []).find((c) => c.type === 'output_text')?.text;
      try { return JSON.parse(said); } catch (cause) { throw new HttpError(502, 'That didn’t work. Try again in a minute.', { cause, detail: 'the checker did not answer in the right shape' }); }
    },
  };
}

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
  };
}
