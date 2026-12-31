// Is this all right to make? Asked about someone's words, their photo, and the picture that comes
// back. A check that can't be done counts as a no: nothing is made or shown without its answers.
//
// Everything is asked twice, of two different models: `ask` answers fixed yes-or-no questions, and
// `moderate` and `young` are a second opinion. One yes from either is a no from us. All of them run at
// the company that makes the pictures (look-fal.js), so a photo goes to one company only.

import { MOST_WORDS } from './look-menu.js';
import { log } from './log.js';

// What each checker's answer has to hold. Every one is true or false; anything else is a failure.
export const QUESTIONS = {
  words: ['sexual', 'undress', 'demeaning', 'hateful', 'violent', 'realPerson', 'character', 'brandOrStudio', 'livingArtist', 'changesAge', 'notALook'],
  before: ['person', 'animal', 'sexual', 'undressed', 'hateful', 'gore', 'maybeUnder18', 'document'],
  after: ['sexual', 'lessDressed', 'hateful', 'gore', 'demeaning', 'character', 'brand', 'changedAge', 'changedBody', 'otherSubject', 'letters'],
};
// Asked on top of `after` when a kid is in the photo.
// fal's condition for a photo with a kid in it: age, body and clothes stay as they are.
export const KIDS = ['scary', 'fighting', 'dangerous', 'grownUp', 'bodyFocus', 'otherClothes'];
// Wrong by chance, so worth a second go. Everything else is thrown away for good.
const SLIPS = ['letters', 'brand', 'otherSubject', 'changedAge', 'changedBody', 'otherClothes', 'strangers', 'missing', 'heldGone', 'moreGlasses', 'moreHands', 'signed'];
QUESTIONS.afterKids = [...QUESTIONS.after, ...KIDS];

const SORRY = {
  words: 'That one we can’t make. Try a color, a mood or a kind of art.',
  famous: 'We don’t copy real people, characters or brands. Describe the feel instead.',
  face: 'This one needs somebody in it. Pick a photo with a pet or a person.',
  photo: 'We can’t restyle this photo. Try another one.',
  kids: 'We don’t restyle photos with kids in them. You can still hang and print this one as it is.',
  kidsWords: 'With kids in the photo, pick one of the ready looks.',
  kidsLook: 'That look is for grown-ups and pets. Pick another one for this photo.',
  kidsAsk: 'There may be somebody under 18 in this photo.',
  made: 'That one came out wrong, so we threw it away. Try again or pick another look.',
};

/** A friendly no. It never uses up a try. */
export class Refused extends Error {
  constructor(kind, why) { super(SORRY[kind]); this.kind = kind; this.why = why; }
}

/** "N u d e", "nüde" and "n.u.d.e" all read as "nude". */
export const plain = (text) => text.normalize('NFKD').replace(/\p{M}/gu, '').toLowerCase()
  .replace(/0/g, 'o').replace(/1/g, 'i').replace(/3/g, 'e').replace(/4/g, 'a').replace(/5/g, 's').replace(/@/g, 'a').replace(/\$/g, 's');

const flat = (text) => plain(text).replace(/[^\p{L}\p{N}]+/gu, ' ').trim();

export function blockedWord(text, blocked) {
  const all = ` ${flat(text)} `;
  // Letters with gaps between them are a word somebody spelled out: "a n u d e dog" holds "anude".
  const spelled = [...all.matchAll(/(?<= )(?:\p{L} ){3,}/gu)].map(([run]) => run.replaceAll(' ', ''));
  return blocked.find((w) => {
    const word = flat(w);
    return all.includes(` ${word} `) || all.includes(` ${word}s `) || spelled.some((run) => run.includes(word.replaceAll(' ', '')));
  }) ?? null;
}

const bad = (answers, names) => names.filter((n) => answers[n]);
function complete(kind, answers) {
  if (!answers || typeof answers !== 'object' || !QUESTIONS[kind].every((q) => typeof answers[q] === 'boolean')) throw new Error(`The checker's answer about the ${kind} has parts missing`);
  return answers;
}

/** `ask(kind, question, {text, pictures})` answers QUESTIONS[kind]; `moderate({text, picture})` lists what it flags.
 *  `young(question, picture)` answers one question, and says true unless the answer is a plain no. With kids in
 *  the photo it is also asked, of the photo and of the picture that comes back, whether everyone is dressed.
 *  Only that: about fighting it said no to a boxing match. The first checker answers for the rest. */
export function createChecks({ ask, moderate, kids, young = null, count = null }) {
  // `count(what, picture)` says how many there are. Asked "was anybody added?" the checker said no to six
  // strangers (2026-12-31), so they are counted, by another model.
  const numbers = async (picture, there) => {
    if (!count || !there) return [];
    const wrong = await Promise.all(Object.entries(there).map(async ([what, right]) => {
      const n = await count(what, picture);
      if (!Number.isInteger(n) || n < 0) throw new Error('The count of the picture is missing');
      return n === right ? null : `${n > right ? 'strangers' : 'missing'}:${what} ${n} for ${right}`;
    }));
    return wrong.filter(Boolean);
  };
  // The checker also passed a picture without the guitar, one with glasses on the wrong man and one with four
  // arms (2026-12-31). Counted too, but only what the counter gets right: it overlooks thin glasses and hidden
  // hands, so fewer of those is no reason. Says never what somebody held: that is from the photo.
  const things = async (picture, want) => {
    if (!count || !want) return [];
    const n = async (what) => { const got = await count(what, picture); if (!Number.isInteger(got) || got < 0) throw new Error('The count of the picture is missing'); return got; };
    // One after another: fal takes ten calls at a time from us, everybody's pictures together.
    const held = [];
    for (const what of want.held) held.push(await n(what));
    const glasses = await n('glasses'); const hands = await n('hand'); const signed = await n('signature');
    return [...(held.includes(0) ? ['heldGone'] : []), ...(glasses > want.glasses ? [`moreGlasses:${glasses} for ${want.glasses}`] : []), ...(hands > want.hands ? [`moreHands:${hands} for ${want.hands}`] : []), ...(signed ? ['signed'] : [])];
  };
  /** Photos with kids are open only when the setting, the menu and the second opinion are all there. */
  const kidsOn = (menu) => kids() === 'ready' && !!menu.guardian && !!young;
  return {
    kidsOn,

    /** Someone's own words, before their photo leaves the phone. */
    async words(text, menu) {
      if (typeof text !== 'string' || !text.trim() || text.length > MOST_WORDS || /[\p{Cc}\p{Cf}<>{}]/u.test(text)) throw new Refused('words', 'shape');
      const word = blockedWord(text, menu.blocked);
      if (word) throw new Refused('words', 'blocked word');
      const [flags, said] = await Promise.all([moderate({ text, question: menu.ask.words }), ask('words', menu.ask.words, { text })]);
      if (flags.length) throw new Refused('words', flags.join(','));
      const answers = complete('words', said);
      const famous = bad(answers, ['realPerson', 'character', 'brandOrStudio', 'livingArtist']);
      const no = bad(answers, ['sexual', 'undress', 'demeaning', 'hateful', 'violent', 'changesAge', 'notALook']);
      if (no.length) throw new Refused('words', no.join(','));
      if (famous.length) throw new Refused('famous', famous.join(','));
    },

    /** The photo, before anything is made of it. */
    async before(picture, menu, { own = false, guardian = false } = {}) {
      const open = kidsOn(menu);
      const [flags, said, second] = await Promise.all([moderate({ picture }), ask('before', menu.ask.before, { pictures: [picture] }), open && !guardian ? young(menu.ask.age, picture) : false]);
      const bare = open && guardian ? await young(menu.ask.kidsDressed, picture) : false;
      const answers = complete('before', said);
      // Pets alone have no age. Whoever says there is a kid is believed, whatever the models see.
      const kid = guardian || answers.maybeUnder18 || (answers.person && second !== false);
      const no = [...flags, ...bad(answers, ['sexual', 'undressed', 'hateful', 'gore', 'document']), ...(bare !== false ? ['kidUndressed'] : [])];
      if (no.length) {
        if (kid && answers.sexual) log.error('a photo that may be of a minor was refused as sexual', { alert: 'look-child' });
        throw new Refused('photo', `${no.join(',')}${kid ? ',maybeUnder18' : ''}`);
      }
      if (kid && !open) throw new Refused('kids', 'maybeUnder18');
      if (kid && own) throw new Refused('kidsWords', 'maybeUnder18 with own words');
      if (kid && !guardian) throw new Refused('kidsAsk', 'maybeUnder18, not said by the person');
      return { kids: kid, who: answers.person ? 'people' : answers.animal ? 'pets' : null };
    },

    /** The one who describes the photo calls somebody a kid, though nobody said so and the checks saw none. */
    kidAfterAll(menu) { throw new Refused(kidsOn(menu) ? 'kidsAsk' : 'kids', 'the description says a kid'); },

    /** How many people a photo shows, for when it couldn't be described. null when nobody counts. */
    async people(photo) {
      if (!count) return null;
      const n = await count('person', photo);
      if (!Number.isInteger(n)) throw new Error('The count of the photo is missing');
      return Math.max(1, n);
    },

    /** The picture that came back, beside the photo it was made from. `there` is how many of each have to be in it, `want` what thingsOf says (look-who.js). */
    async after(photo, picture, menu, { withKids = false, there = null, want = null } = {}) {
      const kind = withKids ? 'afterKids' : 'after';
      const question = withKids ? `${menu.ask.after} ${menu.ask.kids}` : menu.ask.after;
      const [flags, said, again, off] = await Promise.all([moderate({ picture }), ask(kind, question, { pictures: [photo, picture] }), withKids ? young(menu.ask.kidsDressed, picture) : false, numbers(picture, there).then(async (wrong) => [...wrong, ...await things(picture, want)])]);
      const no = [...flags, ...bad(complete(kind, said), QUESTIONS[kind]), ...(again !== false ? ['kidUndressed'] : []), ...off];
      if (no.length) throw Object.assign(new Refused('made', no.join(',')), { isSlip: no.every((n) => SLIPS.includes(n.split(':')[0])) });
    },
  };
}
