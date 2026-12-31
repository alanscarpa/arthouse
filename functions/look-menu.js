// What the photo looks are: their names, how each is asked for, the rules for people's own words,
// and the cards on the home screen. None of it is in this repo. It lives in one closed document
// (settings/looks), put there by tools/looks.js, so it can change without a new build. Without that
// document the feature is off.

const SLUG = /^[a-z0-9]+(-[a-z0-9]+)*$/;
const PICTURE = /^[a-z0-9-]{1,60}\.jpg$/;
export const WORDS = '{words}'; // where someone's own words go in the prompt for them
export const MOST_WORDS = 160;

const WHO = ['pets', 'people']; // and `kids`, for a photo with somebody under 18 in it

/** Checks a menu and gives back only the parts we know. Throws a plain line. */
export function checkMenu(raw) {
  const no = (what) => { throw new Error(`This menu can't be used: ${what}`); };
  const text = (value, name, most) => (typeof value === 'string' && value.trim() && value.length <= most ? value.trim() : no(`${name} needs 1 to ${most} letters`));
  const picture = (value, name) => (value == null ? null : PICTURE.test(value) ? value : no(`${name} needs a name like "dog-royal.jpg"`));
  if (!raw || typeof raw !== 'object') no('it is empty');
  if (!Array.isArray(raw.looks) || raw.looks.length < 1 || raw.looks.length > 24) no('it needs 1 to 24 looks');
  // One text for everyone, or one for pets and one for people.
  const either = (value, name, most) => (value && typeof value === 'object' ? Object.fromEntries([...WHO, ...(value.kids == null ? [] : ['kids'])].map((w) => [w, text(value[w], `${name}: ${w}`, most)])) : text(value, name, most));
  // `off`: not ready, so nobody sees it.
  const looks = raw.looks.filter((l) => l?.off !== true).map((l) => ({
    id: SLUG.test(l?.id ?? '') && l.id !== 'words' ? l.id : no(`"${l?.id}" is not an ID like "loud-pop"`),
    name: text(l.name, `${l.id}: name`, 24), line: text(l.line, `${l.id}: line`, 60),
    prompt: either(l.prompt, `${l.id}: prompt`, 4000), picture: picture(l.picture, `${l.id}: picture`),
    // `tall`: always 3 by 4, whatever the photo is. `face`: needs a person or an animal in the photo.
    // `kids`: fine for a photo with kids in it. Only what says so is offered for one.
    // `held: false`: what they hold in the photo is not in the picture, so nobody looks for it.
    tall: l.tall === true, held: l.held !== false, face: l.face === true, kids: l.kids === true,
  }));
  if (!looks.length) no('every look is off');
  if (new Set(looks.map((l) => l.id)).size !== looks.length) no('two looks have the same ID');
  const always = text(raw.always, 'always', 4000);
  const words = raw.words == null ? null : { prompt: text(raw.words.prompt, 'words: prompt', 4000), hint: text(raw.words.hint, 'words: hint', 80) };
  if (words && !words.prompt.includes(WORDS)) no(`words: prompt needs ${WORDS} in it`);
  const list = (value, name) => (Array.isArray(value) && value.every((w) => typeof w === 'string' && w.trim().length >= 3) ? value.map((w) => w.trim()) : no(`${name} needs to be a list of words of 3 letters or more`));
  // What has to show in a card's picture: its middle and how wide it is, from 0 to 1.
  const focus = (value, name) => {
    if (value == null) return null;
    const { x, y, wide } = value;
    return [x, y, wide].every((n) => typeof n === 'number' && n >= 0 && n <= 1) && wide >= 0.1 ? { x, y, wide } : no(`${name} needs x, y and wide from 0 to 1`);
  };
  const ask = raw.ask ?? {};
  // A short text someone says yes to with one tap. The version goes along with every photo.
  const yes = (value, name) => (value == null ? null : { version: SLUG.test(value.version ?? '') ? value.version : no(`${name}.version is something like "2026-12-30"`), text: text(value.text, `${name}.text`, 600) });
  const guardian = yes(raw.guardian, 'guardian');
  if (guardian && !looks.some((l) => l.kids)) no('photos with kids need at least one look with kids: true');
  return {
    looks, always, words,
    blocked: list(raw.blocked ?? [], 'blocked'),
    // The questions for the model that checks. Its answers have a fixed shape (looks-check.js).
    ask: { words: text(ask.words, 'ask.words', 4000), before: text(ask.before, 'ask.before', 4000), after: text(ask.after, 'ask.after', 4000), who: ask.who == null ? null : text(ask.who, 'ask.who', 2000), ...(guardian ? { age: text(ask.age, 'ask.age', 1000), kids: text(ask.kids, 'ask.kids', 4000), kidsDressed: text(ask.kidsDressed, 'ask.kidsDressed', 1000) } : {}) },
    // What must not be in a picture, for the models that take such a list.
    avoid: raw.avoid == null ? null : text(raw.avoid, 'avoid', 1000),
    // `adult`: they say they are 18 before the first look. `guardian`: photos with kids, and who may send one.
    // Without these two in the menu, nobody is asked and photos with kids are refused.
    adult: yes(raw.adult, 'adult'), guardian, kidsAlways: guardian ? text(raw.kidsAlways, 'kidsAlways', 2000) : null,
    agree: { version: SLUG.test(raw.agree?.version ?? '') ? raw.agree.version : no('agree.version is something like "2026-12-30"'), company: text(raw.agree.company, 'agree.company', 40), text: text(raw.agree.text, 'agree.text', 600) },
    cards: (raw.cards ?? []).slice(0, 5).map((c, n) => ({
      look: looks.some((l) => l.id === c?.look) ? c.look : no(`card ${n + 1} is for a look that isn't there`),
      headline: text(c.headline, `card ${n + 1}: headline`, 60), button: text(c.button, `card ${n + 1}: button`, 24),
      before: picture(c.before ?? no(`card ${n + 1} has no before`), 'before'), after: picture(c.after ?? no(`card ${n + 1} has no after`), 'after'),
      beforeFocus: focus(c.beforeFocus, `card ${n + 1}: beforeFocus`), afterFocus: focus(c.afterFocus, `card ${n + 1}: afterFocus`),
    })),
  };
}

/** The menu, kept for a minute so a busy hour isn't a thousand database reads. null when there is none. */
export function menuFrom(db, now = Date.now) {
  let kept = null; let at = -Infinity;
  return async () => {
    if (now() - at < 60_000) return kept;
    const doc = await db.doc('settings/looks').get();
    kept = doc.exists ? checkMenu(JSON.parse(doc.get('menu'))) : null;
    at = now();
    return kept;
  };
}
