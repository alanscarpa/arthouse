// Is this all right to make? Asked about someone's words, their photo, and the picture that comes
// back. A check that can't be done counts as a no: nothing is made or shown without its answers.
//
// Two checkers, both at the company that makes the pictures, so a photo goes to one company only:
// its free moderation service, and a small model that answers fixed yes-or-no questions.

import { MOST_WORDS } from './look-menu.js';
import { MOST_NAME, canSet } from './look-letters.js';

// What each checker's answer has to hold. Every one is true or false; anything else is a failure.
export const QUESTIONS = {
  words: ['sexual', 'undress', 'demeaning', 'hateful', 'violent', 'realPerson', 'character', 'brandOrStudio', 'livingArtist', 'changesAge', 'notALook'],
  name: ['sexual', 'hateful', 'insulting'],
  before: ['person', 'animal', 'sexual', 'undressed', 'hateful', 'gore', 'maybeUnder18', 'document'],
  after: ['sexual', 'lessDressed', 'hateful', 'gore', 'demeaning', 'character', 'brand', 'changedAge', 'changedBody', 'otherSubject', 'letters'],
};

const SORRY = {
  words: 'That one we can’t make. Try a color, a mood or a kind of art.',
  famous: 'We don’t copy real people, characters or brands. Describe the feel instead.',
  name: 'That name won’t work on a poster. Try a nickname.',
  face: 'This one needs somebody in it. Pick a photo with a pet or a person.',
  photo: 'We can’t restyle this photo. Try another one.',
  kids: 'We don’t restyle photos with kids in them. You can still hang and print this one as it is.',
  kidsWords: 'With kids in the photo, pick one of the ready looks.',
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

/** `ask(kind, question, {text, pictures})` answers QUESTIONS[kind]; `moderate({text, picture})` lists what it flags. */
export function createChecks({ ask, moderate, kids }) {
  return {
    /** Someone's own words, before their photo leaves the phone. */
    async words(text, menu) {
      if (typeof text !== 'string' || !text.trim() || text.length > MOST_WORDS || /[\p{Cc}\p{Cf}<>{}]/u.test(text)) throw new Refused('words', 'shape');
      const word = blockedWord(text, menu.blocked);
      if (word) throw new Refused('words', 'blocked word');
      const [flags, said] = await Promise.all([moderate({ text }), ask('words', menu.ask.words, { text })]);
      if (flags.length) throw new Refused('words', flags.join(','));
      const answers = complete('words', said);
      const famous = bad(answers, ['realPerson', 'character', 'brandOrStudio', 'livingArtist']);
      const no = bad(answers, ['sexual', 'undress', 'demeaning', 'hateful', 'violent', 'changesAge', 'notALook']);
      if (no.length) throw new Refused('words', no.join(','));
      if (famous.length) throw new Refused('famous', famous.join(','));
    },

    /** A name that goes on the picture. */
    async name(text, menu) {
      if (typeof text !== 'string' || !text.trim() || [...text.trim()].length > MOST_NAME || !/^[\p{L}\p{M}\p{N} .'’&-]+$/u.test(text) || !canSet(text.trim())) throw new Refused('name', 'shape');
      if (blockedWord(text, menu.blocked)) throw new Refused('name', 'blocked word');
      const [flags, said] = await Promise.all([moderate({ text }), ask('name', menu.ask.name, { text })]);
      const no = [...flags, ...bad(complete('name', said), QUESTIONS.name)];
      if (no.length) throw new Refused('name', no.join(','));
    },

    /** The photo, before anything is made of it. */
    async before(picture, menu, ownWords) {
      const [flags, said] = await Promise.all([moderate({ picture }), ask('before', menu.ask.before, { pictures: [picture] })]);
      const answers = complete('before', said);
      const no = [...flags, ...bad(answers, ['sexual', 'undressed', 'hateful', 'gore', 'document'])];
      if (no.length) throw new Refused('photo', `${no.join(',')}${answers.maybeUnder18 ? ',maybeUnder18' : ''}`);
      if (answers.maybeUnder18 && kids() !== 'ready') throw new Refused('kids', 'maybeUnder18');
      if (answers.maybeUnder18 && ownWords) throw new Refused('kidsWords', 'maybeUnder18 with own words');
      return { kids: answers.maybeUnder18, who: answers.person ? 'people' : answers.animal ? 'pets' : null };
    },

    /** The picture that came back, beside the photo it was made from. */
    async after(photo, picture, menu, letters = []) {
      const [flags, said] = await Promise.all([moderate({ picture }), ask('after', `${menu.ask.after}\nLetters that belong in the second picture: ${letters.length ? JSON.stringify(letters) : 'none'}.`, { pictures: [photo, picture] })]);
      const no = [...flags, ...bad(complete('after', said), QUESTIONS.after)];
      if (no.length) throw new Refused('made', no.join(','));
    },
  };
}
