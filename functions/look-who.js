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
// Never put into somebody's hands, whatever the photo shows: the rules forbid it, or it belongs to taking the photo.
const NOT_HELD = /\b(nothing|none|empty|guns?|pistols?|rifles?|revolvers?|weapons?|kni(fe|ves)|swords?|axes?|blades?|cigar\w*|smoke|vapes?|pipe|joint|beers?|wine|cocktails?|alcohol|bottles?|cans?|whiske?y|drugs?|syringe|phones?|smartphones?|cameras?|selfie|babies|baby|child|children|kids?|person|people|hands?)\b/;
const DESCRIBED = 6; // of more people than this, only the number is said

const either = (list) => list.map((w) => `"${w}"`).join(', ');
/** Told to the checker after the question in the menu. */
export const SHAPE = `Answer with one JSON object and nothing else: {"people": [...], "animals": [...]}. Each of "people", from left to right: {"is": one of ${either(IS)}, "hair": its length, shape and color in up to 8 words, "skin": one of ${either(SKIN)}, "glasses": true or false, "frames": shape and color of those glasses in up to 5 words, or "none", "beard": one of ${either(BEARD)}, "clothes": kinds and colors, with any hat, in up to 12 words, "holding": what is in their hands in up to 5 words, like "red electric guitar", or "nothing"}. Each of "animals" is one plain word, like "dog". Use only lower case English letters, spaces, commas and hyphens in every text.`;

const words = (value, most) => (typeof value === 'string' && value.length <= most && /^[a-z][a-z ,-]*[a-z]$/i.test(value.trim()) ? value.trim().toLowerCase() : null);

/** The answer with everything odd turned down: words in a photo must not become words in a prompt. null when it can't be used. */
export function readWho(answer) {
  if (!Array.isArray(answer?.people) || !Array.isArray(answer?.animals)) return null;
  if (answer.people.length > 12 || answer.animals.length > 12) return null;
  const people = answer.people.map((p) => {
    const one = { is: IS.includes(p?.is) ? p.is : null, hair: words(p?.hair, 90), skin: SKIN.includes(p?.skin) ? p.skin : null, glasses: p?.glasses, beard: BEARD.includes(p?.beard) ? p.beard : null, clothes: words(p?.clothes, 140) };
    // A nicety, so an odd answer to these two only drops them.
    const frames = words(p?.frames, 50); const holding = words(p?.holding, 50);
    if (one.glasses === true && frames && frames !== 'none') one.frames = frames.replace(/ ?\b(sun)?glasses\b/g, '').trim() || null;
    if (holding && !NOT_HELD.test(holding)) one.holding = holding;
    return one.is && one.hair && one.skin && one.beard && one.clothes && typeof one.glasses === 'boolean' ? one : null;
  });
  const animals = answer.animals.map((a) => (/^[a-z]{2,20}$/i.test(a ?? '') ? a.toLowerCase() : null)).filter((a) => !NO_ANIMAL.test(a ?? ''));
  if (people.includes(null) || animals.includes(null)) return null;
  return { people, animals, young: people.some((p) => YOUNG.includes(p.is)) };
}

const many = (n, one, more) => `${COUNT[n] ?? n} ${n === 1 ? one : more}`;
const list = (all) => (all.length < 2 ? all.join('') : `${all.slice(0, -1).join(', ')} and ${all.at(-1)}`);
const plural = (kind) => ({ fish: 'fish', sheep: 'sheep', mouse: 'mice' })[kind] ?? (/(s|x|ch|sh)$/.test(kind) ? `${kind}es` : /[^aeiou]y$/.test(kind) ? `${kind.slice(0, -1)}ies` : `${kind}s`);
const animalsIn = (animals) => list([...new Set(animals)].map((kind) => { const n = animals.filter((a) => a === kind).length; return many(n, kind, plural(kind)); }));
// Glasses come first: at the end of the line the anime look left them out.
const person = (p) => `${p.is === 'person' ? 'a person' : `a ${p.is}`}${p.glasses ? ` wearing ${p.frames ? `${p.frames} ` : ''}glasses, the frames clearly drawn on the face,` : ''} with ${p.hair}${/\bhair|bald|curls|braids|locs|ponytail|bun\b/.test(p.hair) ? '' : ' hair'}, ${p.skin} skin, ${p.beard === 'none' ? 'no beard' : p.beard === 'stubble' ? 'stubble' : `a ${p.beard}`}${p.glasses ? '' : ', no glasses'}, wearing ${p.clothes}${p.holding ? `, holding ${/^(a|an|the|two|one) /.test(p.holding) ? '' : 'the '}${p.holding} from the photo` : ''}`;

/** `[[for one||for more]]` in a prompt: a gang of one gets company from the model, so the words fit the number. */
export const byNumber = (prompt, n) => prompt.replace(/\[\[(.*?)\|\|(.*?)\]\]/gs, (_, one, more) => (n === 1 ? one : more));

/** `<<when they hold something||when not>>` in a prompt, with `{held}` for what it is. A robe or a space suit pushes a guitar
 *  out unless the scene itself says what the hands do with it. Goes before byNumber, so it may stand inside `[[...]]`. */
export const byHeld = (prompt, held) => prompt.replace(/<<(.*?)\|\|(.*?)>>/gs, (_, some, none) => (held.length ? some : none)).replaceAll('{held}', () => list(held.map((h) => (/^(a|an|the|two|one) /.test(h) ? h : `the ${h}`))));

/** What has to be found in the picture again, from the description: things in hands, and how many wear glasses. */
export const thingsOf = (who) => (who?.people.length && who.people.length <= DESCRIBED
  ? { held: [...new Set(who.people.map((p) => p.holding).filter(Boolean))], glasses: who.people.filter((p) => p.glasses).length, hands: 2 * who.people.length } : null);

/** A few sentences for the prompt. `kind` is what the check of the photo saw: people, pets or null. `n` is how
 *  many people were counted in the photo, for when there is no description. */
export function sayWho(who, kind, n = null) {
  if (!kind) return 'Nobody is in the photo. Remake the place itself, and add no people and no animals.';
  const fur = 'instantly recognizable by face, muzzle, ears and eyes, with fur in exactly the same light or dark colors and the same markings, with a real animal’s body';
  const known = who && (kind === 'people' ? who.people.length : who.animals.length && !who.people.length) ? who : null;
  if (kind === 'pets') {
    return known ? `Exactly ${animalsIn(known.animals)} from the photo and no other animal in front, ${fur}.` : `The same animals as in the photo, exactly as many as it shows and no other in front, ${fur}.`;
  }
  if (!known) return `${n ? `Exactly ${many(n, 'person', 'people')} from the photo, each drawn once, and nobody else anywhere, near or far.` : 'The same people as in the photo, each drawn once, exactly as many as it shows and nobody else anywhere, near or far.'} Each keeps their own face, hair, skin tone, build, clothing colors, and glasses or beard only if they have them in the photo.`;
  const { people, animals } = known;
  const each = people.length > DESCRIBED ? 'Each keeps their own hair, skin tone, build and clothing colors, and glasses or beard only if they have them in the photo.' : `${people.length > 1 ? 'From left to right in the photo: ' : 'It is '}${people.map(person).join('; ')}.`;
  const seeing = people.filter((p) => p.glasses).length;
  const some = seeing && seeing < people.length && people.length <= DESCRIBED ? ` Only ${COUNT[seeing]} of them ${seeing === 1 ? 'wears' : 'wear'} glasses, everybody else has bare eyes.` : '';
  return `Exactly ${many(people.length, 'person', 'people')} from the photo and nobody else anywhere, near or far. ${each}${some} ${people.length > 1 ? 'All of them keep' : 'Keep'} the ${people.length > 1 ? 'faces they have' : 'face'} in the photo.${animals.length ? ` With them ${animalsIn(animals)} from the photo and no other animal, ${fur}.` : ''}`;
}
