// Prints the printer's product numbers and options, to fill in the PRINT_CODES setting. Reads only.
// Run by hand, with sandbox keys in the environment and nowhere else:
//   LUMAPRINTS_KEY=… LUMAPRINTS_SECRET=… node tools/print-codes.js

const { LUMAPRINTS_KEY: key, LUMAPRINTS_SECRET: secret } = process.env;
if (!key || !secret) { console.error('Set LUMAPRINTS_KEY and LUMAPRINTS_SECRET (sandbox) first.'); process.exit(1); }
const wait = (ms) => new Promise((ok) => setTimeout(ok, ms));

async function get(path) {
  await wait(1600); // it takes 40 a minute
  const response = await fetch(`https://us.api-sandbox.lumaprints.com/api/v1${path}`, {
    headers: { Authorization: `Basic ${Buffer.from(`${key}:${secret}`).toString('base64')}` }, redirect: 'error',
  });
  if (!response.ok) throw new Error(`${path}: ${response.status} ${(await response.text()).slice(0, 200)}`);
  return response.json();
}

for (const store of await get('/stores')) console.log('store', JSON.stringify(store));
for (const category of await get('/products/categories')) {
  console.log(`\n${JSON.stringify(category)}`);
  for (const sub of await get(`/products/categories/${category.id ?? category.categoryId}/subcategories`)) {
    if (!/^0\.75in stretched|archival matte|0\.875.*(black|white|oak)/i.test(sub.name)) continue;
    console.log(`  ${sub.subcategoryId}  ${sub.name}  (${sub.requiredDPI} dpi)`);
    for (const o of await get(`/products/subcategories/${sub.subcategoryId}/options`)) console.log(`      ${o.optionId}  ${o.optionGroup}: ${o.optionName}${o.isDefault ? '  (default)' : ''}`);
  }
}
