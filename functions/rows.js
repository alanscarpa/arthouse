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

/** Reads "hung=200/8,sold=40/8": 200 in all, over at least 8 different pieces. */
export function pointsFrom(text) {
  const points = {};
  for (const part of text.split(',').map((p) => p.trim()).filter(Boolean)) {
    const [, what, total, pieces] = /^(hung|sold)=(\d{1,7})\/(\d{1,3})$/.exec(part) ?? [];
    if (!what || Number(pieces) < ROW_LEAST) throw new Error(`TOP_ROW has a part that can't be read: ${part}`);
    points[what] = { total: Number(total), pieces: Number(pieces) };
  }
  return points; // one that is left out never shows
}

const ids = (pieces) => pieces.slice(0, ROW_MOST).map((p) => p.id);

/** `counts` is `{ hung: Map, sold: Map }`, how often in the last days. `pieces` come newest first. */
export function topRow(pieces, counts, points) {
  for (const [what, id, title, why] of [
    ['sold', 'top-sellers', 'Top sellers', 'What people bought most this month'],
    ['hung', 'most-hung', 'Most hung', 'What people tried on their walls most this month'],
  ]) {
    const count = (p) => counts[what].get(p.id) ?? 0;
    const some = pieces.filter((p) => count(p) > 0).sort((a, b) => count(b) - count(a));
    const total = some.reduce((sum, p) => sum + count(p), 0);
    if (points[what] && total >= points[what].total && some.length >= points[what].pieces) return { id, title, why, pieces: ids(some) };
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
    if (!row.genres && !row.tags && !row.pieces) no('say what goes in it: genres, tags or pieces');
  }
  return rows;
}

/** All rows for the app, as `{ id, title, why, pieces: [ids] }`. A row with too little in it is left out. */
export function rowsOf(pieces, written, counts, points) {
  const known = new Map(pieces.map((p) => [p.id, p]));
  const own = written.map((row) => {
    const named = (row.pieces ?? []).map((id) => known.get(id)).filter(Boolean);
    const fits = row.genres || row.tags
      ? pieces.filter((p) => !named.includes(p) && (row.genres?.includes(p.genre) || row.tags?.some((t) => p.tags.includes(t))))
      : [];
    return { id: row.id, title: row.title, why: row.why ?? null, pieces: ids([...named, ...fits]) };
  });
  return [topRow(pieces, counts, points), ...own, { id: 'just-in', title: 'Just in', why: null, pieces: ids(pieces) }]
    .filter((row) => row.pieces.length >= ROW_LEAST);
}
