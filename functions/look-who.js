// Who is in the photo, in words, for the model that draws. Without the number of people it invents
// strangers, and without a line on each it loses beards and moves glasses to the wrong face.
// Made from the photo just before the picture, used once, and never logged or stored.

/** Where it goes in a prompt. */
export const WHO = '{who}';

const COUNT = ['no', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten', 'eleven', 'twelve'];
const IS = ['woman', 'man', 'person', 'girl', 'boy', 'child', 'baby'];
const YOUNG = ['girl', 'boy', 'child', 'baby'];
const SKIN = ['very fair', 'fair', 'light brown', 'medium brown', 'dark brown', 'very dark brown'];
const BEARD = ['none', 'stubble', 'mustache', 'short beard', 'full beard'];
// The checker calls a cactus in somebody's hands an animal, and the prompt would give it fur.
const NO_ANIMAL = /^(cactus|cacti|plants?|flowers?|trees?|succulent|bouquet|toys?|teddy|teddybear|doll|statue|figurine|food|cake|none|human|person|people|man|woman)$/;
const DESCRIBED = 6; // of more people than this, only the number is said

const either = (list) => list.map((w) => `"${w}"`).join(', ');
/** Told to the checker after the question in the menu. */
export const SHAPE = `Answer with one JSON object and nothing else: {"people": [...], "animals": [...]}. Each of "people", from left to right: {"is": one of ${either(IS)}, "hair": its length, shape and color in up to 8 words, "skin": one of ${either(SKIN)}, "glasses": true or false, "beard": one of ${either(BEARD)}, "clothes": kinds and colors in up to 12 words}. Each of "animals" is one plain word, like "dog". Use only lower case English letters, spaces, commas and hyphens in every text.`;

const words = (value, most) => (typeof value === 'string' && value.length <= most && /^[a-z][a-z ,-]*[a-z]$/i.test(value.trim()) ? value.trim().toLowerCase() : null);

/** The answer with everything odd turned down: words in a photo must not become words in a prompt. null when it can't be used. */
export function readWho(answer) {
  if (!Array.isArray(answer?.people) || !Array.isArray(answer?.animals)) return null;
  if (answer.people.length > 12 || answer.animals.length > 12) return null;
  const people = answer.people.map((p) => {
    const one = { is: IS.includes(p?.is) ? p.is : null, hair: words(p?.hair, 90), skin: SKIN.includes(p?.skin) ? p.skin : null, glasses: p?.glasses, beard: BEARD.includes(p?.beard) ? p.beard : null, clothes: words(p?.clothes, 140) };
    return one.is && one.hair && one.skin && one.beard && one.clothes && typeof one.glasses === 'boolean' ? one : null;
  });
  const animals = answer.animals.map((a) => (/^[a-z]{2,20}$/i.test(a ?? '') ? a.toLowerCase() : null)).filter((a) => !NO_ANIMAL.test(a ?? ''));
  if (people.includes(null) || animals.includes(null)) return null;
  return { people, animals, young: people.some((p) => YOUNG.includes(p.is)) };
}

const many = (n, one, more) => `${COUNT[n]} ${n === 1 ? one : more}`;
const list = (all) => (all.length < 2 ? all.join('') : `${all.slice(0, -1).join(', ')} and ${all.at(-1)}`);
const plural = (kind) => ({ fish: 'fish', sheep: 'sheep', mouse: 'mice' })[kind] ?? (/(s|x|ch|sh)$/.test(kind) ? `${kind}es` : /[^aeiou]y$/.test(kind) ? `${kind.slice(0, -1)}ies` : `${kind}s`);
const animalsIn = (animals) => list([...new Set(animals)].map((kind) => { const n = animals.filter((a) => a === kind).length; return many(n, kind, plural(kind)); }));
// Glasses come first: at the end of the line the anime look left them out.
const person = (p) => `${p.is === 'person' ? 'a person' : `a ${p.is}`}${p.glasses ? ' wearing glasses, the frames clearly drawn on the face,' : ''} with ${p.hair}${/\bhair|bald|curls|braids|locs|ponytail|bun\b/.test(p.hair) ? '' : ' hair'}, ${p.skin} skin, ${p.beard === 'none' ? 'no beard' : p.beard === 'stubble' ? 'stubble' : `a ${p.beard}`}${p.glasses ? '' : ', no glasses'}, wearing ${p.clothes}`;

/** A few sentences for the prompt. `kind` is what the check of the photo saw: people, pets or null. */
export function sayWho(who, kind) {
  if (!kind) return 'Nobody is in the photo. Remake the place itself, and add no people and no animals.';
  const fur = 'instantly recognizable by face, muzzle, ears and eyes, with fur in exactly the same light or dark colors and the same markings, with a real animal’s body';
  const known = who && (kind === 'people' ? who.people.length : who.animals.length && !who.people.length) ? who : null;
  if (kind === 'pets') {
    return known ? `Exactly ${animalsIn(known.animals)} from the photo and no other animal in front, ${fur}.` : `The same animals as in the photo, exactly as many as it shows and no other in front, ${fur}.`;
  }
  if (!known) return 'The same people as in the photo, each drawn once, exactly as many as it shows and nobody else. Each keeps their own face, hair, skin tone, build, clothing colors, and glasses or beard only if they have them in the photo.';
  const { people, animals } = known;
  const each = people.length > DESCRIBED ? 'Each keeps their own hair, skin tone, build and clothing colors, and glasses or beard only if they have them in the photo.' : `${people.length > 1 ? 'From left to right in the photo: ' : 'It is '}${people.map(person).join('; ')}.`;
  return `Exactly ${many(people.length, 'person', 'people')} from the photo and nobody else in front. ${each} ${people.length > 1 ? 'All of them keep' : 'Keep'} the ${people.length > 1 ? 'faces they have' : 'face'} in the photo.${animals.length ? ` With them ${animalsIn(animals)} from the photo and no other animal, ${fur}.` : ''}`;
}
