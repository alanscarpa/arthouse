// Someone's own photo, made into art.
//
//   waiting   asked for and allowed, the photo isn't here yet
//   making    the photo is here and being worked on
//   done      the picture is ready. Kept for a day, so a lost connection doesn't lose it.
//   refused   we said no. It cost no try.
//   failed    something broke. It cost no try.
//
// The photo itself is never written down: it stays in this server's memory while the picture is
// made. What someone gets is what gets printed: an order prints the very picture they hung, made
// bigger (photo.js), never a new one.
//
// Everything outside (database, files, the maker, clock) is passed in, so tests can stand in.

import sharp from 'sharp';
import { HttpError } from './errors.js';
import { log, why, lost } from './log.js';
import { newOrderId as newId } from './orders.js';
import { Refused } from './look-check.js';
import { WORDS } from './look-menu.js';
import { WHO, readWho, sayWho, byNumber, byHeld, thingsOf } from './look-who.js';

const HOUR = 3600_000;
const DAY = 24 * HOUR;
export const KEEP_HOURS = 24;
export const KEEP_REPORTED_DAYS = 7;
// With kids in it a picture is only kept in case the connection dropped, or for a person to look at a report.
export const KEEP_KIDS_HOURS = 1;
export const KEEP_KIDS_REPORTED_HOURS = 24;
export const KEEP_YES_DAYS = 3 * 365;
// A second go has to end before this function is stopped, at 300 seconds. The model for kids takes over a
// minute. A phone that stopped waiting asks what became of its picture.
const TIME_FOR_ANOTHER = 120_000;
const WAIT = 15 * 60_000; // for the photo
const STUCK = 10 * 60_000; // longer than the function may run
const LONG = 1536; // what we send on: plenty for a face, small enough to be quick
const MOST_PIXELS = 50_000_000;
export const MAX_PHOTO = 8 * 1024 * 1024;
export const SIZE = { tall: [1200, 1600], wide: [1600, 1200] }; // 3 by 4, the shape of our prints
const LOOK_ID = /^[A-HJKMNP-Z2-9]{10}$/;
const WHYS = ['wrong', 'offensive', 'not-me', 'other'];
const PAID = new Set(['paid', 'printing', 'shipped', 'problem']);

export const madePath = (id) => `looks/${id}/made.jpg`;

/** The photo as it is sent on: smaller, upright, and without location or any other hidden data. */
export async function cleanPhoto(bytes) {
  if (!Buffer.isBuffer(bytes) || bytes.length === 0) throw new HttpError(400, 'The photo did not arrive. Try again.');
  if (bytes.length > MAX_PHOTO) throw new HttpError(413, 'That photo is too big to send.');
  try {
    const image = sharp(bytes, { limitInputPixels: MOST_PIXELS, failOn: 'error' });
    const facts = await image.metadata();
    if (facts.format !== 'jpeg') throw new Error(`a ${facts.format}`);
    const { width, height } = facts.autoOrient;
    if (Math.min(width, height) < 256) throw new HttpError(422, 'That photo is too small. Pick a bigger one.', { reason: 'small' });
    const photo = await image.autoOrient().resize(LONG, LONG, { fit: 'inside', withoutEnlargement: true }).flatten({ background: '#ffffff' }).toColourspace('srgb').jpeg({ quality: 90 }).toBuffer();
    return { photo, wide: width > height };
  } catch (cause) {
    if (cause instanceof HttpError) throw cause;
    throw new HttpError(415, 'That photo could not be read.', { cause });
  }
}

export function createLooks({ db, bucket, maker, checks, menu, limits, testers = [], device = null, live, now = Date.now, FieldValue }) {
  const looks = db.collection('looks');
  const day = () => new Date(now()).toISOString().slice(0, 10);
  const triesRef = (uid) => db.doc(`tries/${uid}`);
  const mineRef = (uid) => db.doc(`usage/looks_${uid}_${day()}`);
  const allRef = () => db.doc(`usage/looks_${day()}`);
  const until = () => new Date(now() + 3 * DAY);

  async function open() {
    const m = await menu();
    if (!m) throw new HttpError(503, 'Photo looks are closed right now.', { reason: 'off' });
    return m;
  }

  /** Free ones, and more for each print they bought. Counted from the orders, so a refund takes them back. */
  async function allowed(uid) {
    const found = await db.collection('orders').where('uid', '==', uid).limit(50).get();
    const bought = found.docs.filter((o) => PAID.has(o.get('status')) && o.get('live') === live && !o.get('uncounted')).length;
    return limits.free + limits.perOrder * Math.min(bought, limits.countedOrders ?? 10);
  }
  async function left(uid) {
    const [most, tries] = await Promise.all([allowed(uid), triesRef(uid).get()]);
    return Math.max(0, most - (tries.get('used') ?? 0));
  }
  // Our own test accounts, by the ID of the guest account, from the server's settings only. Nothing a phone
  // says makes it one, and with real selling on there are none. They run past their tries and nothing
  // else: the cap for everyone, the daily limits and the money left for the maker hold for them too.
  // `left` stays the honest number, so the phone can show both sides.
  const isTester = (uid) => !live && testers.includes(uid);
  const none = () => new HttpError(402, 'You’re out of tries. A print gets you more.', { reason: 'no-tries' });

  /** A new guest account on a phone that already had its free tries starts with none left. */
  async function meet(uid, token) {
    if (!device || (await triesRef(uid).get()).exists) return;
    if (typeof token !== 'string' || !/^[A-Za-z0-9+/=]{100,6000}$/.test(token)) throw new HttpError(400, 'Update Arthouse and try again.', { reason: 'no-device' });
    // If Apple can't be reached the person gets their tries: the daily limits still hold.
    const used = await device.used(token).catch(lost('device not checked', false));
    await triesRef(uid).create({ used: used ? limits.free : 0 }).catch(() => {}); // a second tap got here first
  }

  async function owned(uid, id) {
    const missing = () => new HttpError(404, 'That picture isn’t here any more.', { reason: 'gone' });
    if (typeof id !== 'string' || !LOOK_ID.test(id)) throw missing();
    const doc = await looks.doc(id).get();
    if (!doc.exists || doc.get('uid') !== uid) throw missing();
    return doc;
  }

  /** Counts someone asking, whatever comes of it. Checks cost a little too, and a no is worth limiting. */
  const asking = (uid) => db.runTransaction(async (t) => {
    const mine = await t.get(mineRef(uid));
    if ((mine.get('asked') ?? 0) >= limits.asksPerPerson || (mine.get('refused') ?? 0) >= limits.refusalsPerPerson) {
      throw new HttpError(429, 'That’s enough for today. Come back tomorrow.', { reason: 'limit' });
    }
    t.set(mineRef(uid), { asked: (mine.get('asked') ?? 0) + 1, until: until() }, { merge: true });
  });

  /** Takes a try and a place under today's cap, in one go, so two at once can't slip past. */
  const take = (uid, ref, most) => db.runTransaction(async (t) => {
    const [look, tries, all] = await Promise.all([t.get(ref), t.get(triesRef(uid)), t.get(allRef())]);
    if (look.get('status') !== 'waiting') throw new HttpError(409, 'That one is already being made.', { reason: 'busy' });
    const used = tries.get('used') ?? 0;
    const made = all.get('made') ?? 0;
    if (used >= most) throw none();
    if (made >= limits.perDay) {
      log.error('daily cap on photo looks reached', { alert: 'looks-cap', made });
      throw new HttpError(503, 'We’ve made all we can today. Come back tomorrow.', { reason: 'full' });
    }
    if (made + 1 === Math.ceil(limits.perDay * 0.8)) log.error('photo looks at 80% of the daily cap', { alert: 'looks-cap', made: made + 1 });
    t.set(triesRef(uid), { used: used + 1 }, { merge: true });
    t.set(allRef(), { made: made + 1, until: until() }, { merge: true });
    t.update(ref, { status: 'making', startedAt: new Date(now()) });
    return used + 1;
  });

  /** Gives the try back, once. `unspent` also frees the place under the cap, when nothing was made. */
  const giveBack = (uid, ref, status, { refused = false, unspent = false } = {}) => db.runTransaction(async (t) => {
    const [look, tries, all, mine] = await Promise.all([t.get(ref), t.get(triesRef(uid)), t.get(allRef()), t.get(mineRef(uid))]);
    if (look.get('status') !== 'making') return;
    t.set(triesRef(uid), { used: Math.max(0, (tries.get('used') ?? 1) - 1) }, { merge: true });
    if (unspent) t.set(allRef(), { made: Math.max(0, (all.get('made') ?? 1) - 1) }, { merge: true });
    if (refused) t.set(mineRef(uid), { refused: (mine.get('refused') ?? 0) + 1, until: until() }, { merge: true });
    t.update(ref, { status, words: FieldValue.delete() });
  });

  const saidNo = (error, extra = {}) => {
    log.warn('photo look refused', { kind: error.kind, because: error.why, ...extra });
    return new HttpError(422, error.message, { reason: `refused-${error.kind}` });
  };

  /** What this person told us, with the version of the text. Outlives the picture. */
  const remember = (uid, m) => (m.adult ? triesRef(uid).set({ adult: m.adult.version, adultAt: new Date(now()) }, { merge: true }) : null);

  /** A picture is still worth making without it, so a failure only costs the likeness. Never logs what it says. */
  async function describe(photo, m) {
    const answer = await maker.describe(m.ask.who, photo).catch((error) => { if (error.status === 503) throw error; lost('photo not described')(error); });
    const seen = readWho(answer);
    if (answer && !seen) log.warn('the description of a photo had an odd shape');
    return seen;
  }

  const drop = (id) => bucket.file(madePath(id)).delete({ ignoreNotFound: true });

  return {
    /** What the phone shows: the looks, the cards for the home screen, and how many tries are left. */
    async menu(uid, link) {
      const m = await menu();
      if (!m) return { on: false, looks: [], cards: [] };
      const show = (file) => (file ? link(file) : null);
      const kidsOn = checks.kidsOn(m);
      return {
        on: true, left: await left(uid), free: limits.free, perOrder: limits.perOrder,
        looks: m.looks.map(({ id, name, line, picture, kids }) => ({ id, name, line, picture: show(picture), ...(kidsOn ? { kids } : {}) })),
        words: m.words ? { hint: m.words.hint } : null,
        cards: m.cards.map((c) => ({ ...c, before: show(c.before), after: show(c.after) })),
        agree: m.agree, adult: m.adult, guardian: kidsOn ? m.guardian : null,
      };
    },

    /** Someone picked a look, or wrote their own. Their words are checked before the photo is sent. */
    async ask(uid, body, tapId) {
      const m = await open();
      // Apple's rule and ours: nobody's photo goes on without a yes to this very text.
      if (body?.agreed !== m.agree.version) throw new HttpError(428, 'Say yes to how your photo is used first.', { reason: 'agree' });
      // And only from someone who said they are 18.
      if (m.adult && body.adult !== m.adult.version) throw new HttpError(428, 'Photo looks are for people who are 18 or older.', { reason: 'adult' });
      // "There's a kid in it, and I'm the parent or have the parent's OK."
      const guardian = body.guardian != null;
      if (guardian && body.guardian !== m.guardian?.version) throw new HttpError(428, 'Have another look at the question about kids.', { reason: 'guardian' });
      const own = body.look == null;
      const look = own ? null : m.looks.find((l) => l.id === body.look);
      if (own ? !m.words || typeof body.words !== 'string' : !look || body.words != null) throw new HttpError(400, 'Pick a look.');
      if (guardian) {
        if (!checks.kidsOn(m)) throw saidNo(new Refused('kids', 'photos with kids are off'));
        if (own) throw saidNo(new Refused('kidsWords', 'own words with a kid'));
        if (!look.kids) throw saidNo(new Refused('kidsLook', 'not a look for kids'));
      }
      await meet(uid, body.device);
      await remember(uid, m);
      if (await left(uid) < 1 && !isTester(uid)) throw none();
      await asking(uid);
      if (own) {
        try { await checks.words(body.words, m); } catch (error) {
          if (!(error instanceof Refused)) throw error;
          await mineRef(uid).set({ refused: FieldValue.increment(1), until: until() }, { merge: true });
          throw saidNo(error);
        }
      }
      const id = newId();
      const batch = db.batch();
      batch.create(looks.doc(id), {
        uid, status: 'waiting', look: look?.id ?? 'words', ...(own ? { words: body.words.trim() } : {}),
        agreed: m.agree.version, ...(m.adult ? { adult: m.adult.version } : {}), ...(guardian ? { guardian: m.guardian.version } : {}), tapId: tapId ?? null, madeAt: null, dropAt: new Date(now() + WAIT),
      });
      // The parent's yes outlives the picture: who, when and to which words. Nothing about the photo or the kid.
      if (guardian) batch.create(db.doc(`yeses/${id}`), { uid, guardian: m.guardian.version, text: m.guardian.text, at: new Date(now()), until: new Date(now() + KEEP_YES_DAYS * DAY) });
      await batch.commit();
      return { id, left: await left(uid) };
    },

    /** The photo arrives, and the picture is made while the phone waits. */
    async make(uid, id, bytes, deviceToken = null) {
      const m = await open();
      const doc = await owned(uid, id);
      const { photo, wide } = await cleanPhoto(bytes);
      const own = doc.get('look') === 'words';
      const look = own ? null : m.looks.find((l) => l.id === doc.get('look'));
      if (own ? !m.words : !look) throw new HttpError(410, 'That look isn’t here any more. Pick another one.');
      const most = await allowed(uid);
      const used = await take(uid, doc.ref, isTester(uid) ? Infinity : most);
      let spent = false;
      const began = now();
      try {
        const { kids, who } = await checks.before(photo, m, { own, guardian: doc.get('guardian') != null });
        if (kids && !look.kids) throw new Refused('kidsLook', 'not a look for kids');
        if (look?.face && !who) throw new Refused('face', 'nobody in it');
        const base = own ? m.words.prompt : (kids && who === 'people' && look.prompt.kids) || (look.prompt[who ?? 'people'] ?? look.prompt);
        const seen = base.includes(WHO) && who && m.ask.who && maker.describe ? await describe(photo, m) : null;
        if (seen?.young && !kids) checks.kidAfterAll(m);
        // How many have to be in the picture. A place may keep its passers-by, so nobody counts those.
        const people = who === 'people' ? seen?.people.length || await checks.people(photo) : null;
        const there = who === 'people' ? people && { person: people } : who === 'pets' ? { person: 0 } : null;
        for (const kind of there && seen ? seen.animals : []) there[kind] = (there[kind] ?? 0) + 1;
        const things = who === 'people' ? thingsOf(seen) : null;
        const want = things && look?.held === false ? { ...things, held: [] } : things;
        // Functions, so "$&" in someone's words stays just that.
        const prompt = `${byNumber(byHeld(base, want?.held ?? []), people ?? (seen?.animals.length || null)).replace(WHO, () => sayWho(seen, who, people)).replace(WORDS, () => JSON.stringify(doc.get('words')))}\n\n${m.always}${kids ? `\n\n${m.kidsAlways}` : ''}`;
        const [width, height] = wide && !look?.tall ? SIZE.wide : SIZE.tall;
        spent = true;
        const paint = async () => {
          const { bytes: raw, tokens } = await maker.paint({ photo, prompt, avoid: m.avoid, width, height, uid, kids });
          const made = await sharp(raw, { limitInputPixels: MOST_PIXELS }).resize(width, height, { fit: 'cover' }).flatten({ background: '#ffffff' }).toColourspace('srgb').jpeg({ quality: 95, chromaSubsampling: '4:4:4' }).toBuffer();
          await checks.after(photo, made, m, { withKids: kids, there, want });
          return { made, tokens };
        };
        let again = false;
        const { made, tokens } = await paint().catch((error) => {
          // Writing, a stranger or a wrong face slipped in: chance, so one more go, checked just the same. Anything worse stays a no.
          if (!error.isSlip || now() - began > TIME_FOR_ANOTHER) throw error;
          log.info('photo look painted again', { lookId: id, look: doc.get('look'), because: error.why });
          again = true;
          return paint();
        });
        await bucket.file(madePath(id)).save(made, { resumable: false, contentType: 'image/jpeg', metadata: { cacheControl: 'private, no-store' } });
        await doc.ref.update({ status: 'done', words: FieldValue.delete(), madeAt: new Date(now()), dropAt: new Date(now() + (kids ? KEEP_KIDS_HOURS : KEEP_HOURS) * HOUR), ...(kids ? { kids } : {}) });
        log.info('photo look made', { lookId: id, look: doc.get('look'), kids, by: maker.name, ms: now() - began, again, tokens });
        if (device && deviceToken && used === limits.free) await device.mark(deviceToken).catch(lost('device not marked'));
        return { id, status: 'done', left: Math.max(0, most - used), width, height };
      } catch (error) {
        const refused = error instanceof Refused;
        // A question back is no refusal, so it doesn't count towards the day's.
        await giveBack(uid, doc.ref, refused ? 'refused' : 'failed', { refused: refused && error.kind !== 'kidsAsk', unspent: !spent })
          .catch(lost('try not given back yet, the sweep will'));
        if (refused) throw saidNo(error, { lookId: id, look: doc.get('look') });
        throw error;
      }
    },

    /** For a phone that lost its connection while it waited. */
    async one(uid, id) {
      const doc = await owned(uid, id);
      return { id, status: doc.get('status'), left: await left(uid) };
    },

    async picture(uid, id) {
      const doc = await owned(uid, id);
      if (doc.get('status') !== 'done') throw new HttpError(404, 'That picture isn’t here any more.', { reason: 'gone' });
      const [bytes] = await bucket.file(madePath(id)).download();
      return bytes;
    },

    /** Someone says a picture is wrong. It is kept a week so a person can look at it. */
    async report(uid, id, body) {
      const doc = await owned(uid, id);
      const because = WHYS.includes(body?.why) ? body.why : 'other';
      if (doc.get('status') !== 'done') throw new HttpError(404, 'That picture isn’t here any more.', { reason: 'gone' });
      await doc.ref.update({ reported: because, dropAt: new Date(now() + (doc.get('kids') ? KEEP_KIDS_REPORTED_HOURS * HOUR : KEEP_REPORTED_DAYS * DAY)) });
      log.error('a picture was reported', { alert: 'look-reported', lookId: id, look: doc.get('look'), because });
      return { ok: true };
    },

    async remove(uid, id) {
      const doc = await owned(uid, id);
      if (doc.get('status') === 'making') throw new HttpError(409, 'That one is still being made.', { reason: 'busy' });
      await drop(id);
      await doc.ref.delete();
      return { ok: true };
    },

    /** Every hour: gives back tries that got stuck, and deletes what is past its time. */
    async sweep() {
      const each = async (query, work) => {
        for (const d of (await query.limit(200).get()).docs) await work(d).catch((error) => log.warn('sweep skipped one', { lookId: d.id, ...why(error) }));
      };
      await each(looks.where('status', '==', 'making'), async (d) => {
        if (d.get('startedAt').toMillis() < now() - STUCK) await giveBack(d.get('uid'), d.ref, 'failed');
      });
      await each(looks.where('dropAt', '<', new Date(now())), async (d) => {
        if (d.get('status') === 'making') return;
        await drop(d.id);
        await d.ref.delete();
      });
    },
  };
}
