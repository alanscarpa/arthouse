// The same model and the same questions as look-maker.js, reached through fal. For the trial on one
// phone only (looks-trial.js): fal wants everyone who uses an app built on it to be 18, so the shop
// itself goes straight to the maker.
//
// The photo goes along inside the request, never as a link. fal is asked to keep neither what we
// send nor what comes back.

import { HttpError } from './errors.js';
import { Refused, QUESTIONS } from './look-check.js';

const SORRY = 'That didn’t work. Try again in a minute.';
const dataUrl = (jpeg) => `data:image/jpeg;base64,${jpeg.toString('base64')}`;

/** `pay(cents, what)` runs before every call and throws when the money is used up (purse.js). */
export function fal({ key, imageModel, quality, checkModel, pay, prices, log = () => {}, fetch: get = fetch }) {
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
    } catch (cause) { throw new HttpError(502, SORRY, { cause, detail: path }); }
    const answer = await response.json().catch(() => null);
    log({ path, status: response.status, units: response.headers.get('x-fal-billable-units'), usage: answer?.usage ?? null });
    if (response.ok && answer) return answer;
    const first = Array.isArray(answer?.detail) ? answer.detail[0] : null;
    if (first?.type === 'content_policy_violation') throw new Refused('made', 'the maker refused');
    throw new HttpError(502, SORRY, { detail: `${path}: ${response.status} ${first?.type ?? ''} ${first?.msg ?? (typeof answer?.detail === 'string' ? answer.detail : '')}` });
  }

  return {
    name: 'fal',
    async paint({ photo, prompt, width, height }) {
      await pay(prices.paint, 'paint');
      const answer = await call(imageModel, {
        prompt, image_urls: [dataUrl(photo)], image_size: { width, height }, quality, num_images: 1, output_format: 'png', sync_mode: true,
      }, 145);
      // Asked for in the answer itself (sync_mode). A link would be a copy on their side.
      const [, text] = /^data:image\/\w+;base64,([A-Za-z0-9+/=]+)$/.exec(answer.images?.[0]?.url ?? '') ?? [];
      if (!text) throw new HttpError(502, SORRY, { detail: 'no picture in the answer' });
      return { bytes: Buffer.from(text, 'base64'), tokens: null };
    },
    // fal has no free moderation service. The questions below cover the same ground.
    moderate: async () => [],
    async ask(kind, question, { text, pictures = [] }) {
      await pay(prices.ask, `ask ${kind}`);
      const answer = await call('openrouter/router/vision', {
        model: checkModel, max_tokens: 2000,
        system_prompt: `${question}\n\nAnswer with one JSON object and nothing else. Its keys are exactly: ${QUESTIONS[kind].join(', ')}. Every value is true or false.`,
        prompt: text ? JSON.stringify({ words: text }) : pictures.length > 1 ? 'The two pictures.' : 'The photo.',
        image_urls: pictures.map(dataUrl),
      }, 45);
      const said = String(answer.output ?? '');
      try { return JSON.parse(said.slice(said.indexOf('{'), said.lastIndexOf('}') + 1)); } catch (cause) { throw new HttpError(502, SORRY, { cause, detail: 'the checker did not answer in the right shape' }); }
    },
  };
}
