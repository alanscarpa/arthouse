// The rows people browse, each with a name and a reason. The app shows them in this order.
//
//   1. The top row. "Our picks" at first, then "Most hung", then "Top sellers", each only once
//      there are enough real numbers behind it (TOP_ROW). It never shows a number that isn't true.
//   2. The rows from the list we write ourselves (tools/art.js rows).
//   3. "Just in".
// Rows about one person's taste, like "Because bruh", are made on their phone, not here.

const SLUG = /^[a-z0-9]+(-[a-z0-9]+)*$/;
const ROW_MOST = 20;
const ROW_LEAST = 3; // fewer looks broken

/**
 * Reads "hung=500/10/20/100,sold=50/10/3": 500 in all, over at least 10 different pieces with 20 or
 * more each, by at least 100 people. The last two can be left out.
 */
export function pointsFrom(text) {
  const points = {};
  for (const part of text.split(',').map((p) => p.trim()).filter(Boolean)) {
    const [, what, total, pieces, each, people] = /^(hung|sold)=(\d{1,7})\/(\d{1,3})(?:\/(\d{1,5}))?(?:\/(\d{1,7}))?$/.exec(part) ?? [];
    if (!what || Number(pieces) < ROW_LEAST) throw new Error(`TOP_ROW has a part that can't be read: ${part}`);
    points[what] = { total: Number(total), pieces: Number(pieces), each: Number(each ?? 1), people: Number(people ?? 0) };
  }
  return points; // one that is left out never shows
}

const ids = (pieces) => pieces.slice(0, ROW_MOST).map((p) => p.id);

/** `counts` comes from `counted` in art.js. `pieces` come newest first. */
export function topRow(pieces, counts, points) {
  for (const [what, order, id, title, why, people] of [
    ['sold', counts.fresh, 'top-sellers', 'Top sellers', 'What people bought this month', Infinity],
    ['hung', counts.hung, 'most-hung', 'Most hung', 'What people tried on their walls lately', counts.people],
  ]) {
    const need = points[what];
    if (!need) continue;
    const count = (p) => counts[what].get(p.id) ?? 0;
    const total = pieces.reduce((sum, p) => sum + Math.max(count(p), 0), 0);
    const strong = pieces.filter((p) => count(p) >= Math.max(need.each, 1));
    if (total < need.total || strong.length < need.pieces || people < need.people) continue;
    return { id, title, why, pieces: ids(strong.sort((a, b) => order.get(b.id) - order.get(a.id))) };
  }
  const picks = pieces.filter((p) => p.pick);
  return { id: 'our-picks', title: 'Our picks', why: null, pieces: ids(picks.length >= ROW_LEAST ? picks : pieces) };
}

/** What is wrong with the rows we write ourselves. Throws a plain line. */
export function checkRows(rows) {
  if (!Array.isArray(rows) || rows.length > 30) throw new Error('The rows need to be a list of up to 30');
  const used = new Set();
  for (const row of rows) {
    const no = (what) => { throw new Error(`Row "${row?.id}": ${what}`); };
    const words = (v) => v === undefined || (Array.isArray(v) && v.length > 0 && v.length <= 200 && v.every((w) => typeof w === 'string' && SLUG.test(w)));
    if (!SLUG.test(row?.id ?? '') || used.has(row.id)) no('id needs to be a word like "over-the-bed", used once');
    used.add(row.id);
    if (typeof row.title !== 'string' || !row.title.trim() || row.title.length > 40) no('title needs 1 to 40 letters');
    if (row.why != null && (typeof row.why !== 'string' || row.why.length > 80)) no('why is up to 80 letters');
    if (!words(row.genres) || !words(row.tags) || !words(row.pieces)) no('genres, tags and pieces are lists of words');
    if (row.sets !== undefined && !(Array.isArray(row.sets) && row.sets.length > 0 && row.sets.length <= 20 && row.sets.every((set) => words(set ?? null) && set.length >= 2 && set.length <= 6))) no('sets are lists of 2 to 6 pieces');
    if (!row.genres && !row.tags && !row.pieces && !row.sets) no('say what goes in it: genres, tags, pieces or sets');
  }
  return rows;
}

/** All rows for the app, as `{ id, title, why, pieces: [ids] }`, or `sets: [[ids]]` to hang together. A row with too little in it is left out. */
export function rowsOf(pieces, written, counts, points) {
  const known = new Map(pieces.map((p) => [p.id, p]));
  const own = written.map((row) => {
    const named = (row.pieces ?? []).map((id) => known.get(id)).filter(Boolean);
    const fits = row.genres || row.tags
      ? pieces.filter((p) => !named.includes(p) && (row.genres?.some((g) => p.genres.includes(g)) || row.tags?.some((t) => p.tags.includes(t))))
      : [];
    const sets = (row.sets ?? []).filter((set) => set.every((id) => known.has(id)));
    return { id: row.id, title: row.title, why: row.why ?? null, pieces: ids([...named, ...fits]), ...(sets.length ? { sets } : {}) };
  });
  return [topRow(pieces, counts, points), ...own, { id: 'just-in', title: 'Just in', why: null, pieces: ids(pieces) }]
    .filter((row) => row.sets || row.pieces.length >= ROW_LEAST);
}
