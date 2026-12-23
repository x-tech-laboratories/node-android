'use strict';
// Run inside the Android app by libnode.so, started with
// --icu-data-dir=<dir> pointing at the full ICU data file for this ICU
// version. Checks that an English-only ICU build then formats other
// languages.
// argv: icu.js <files_dir>
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');

const [filesDir] = process.argv.slice(2);
let ok = false;
let detail;
try {
  const jan = new Date(2026, 0, 1);
  const de = new Intl.DateTimeFormat('de-DE', { month: 'long' });
  detail = {
    icu: process.versions.icu,
    icuDataDir: process.execArgv,
    de: de.format(jan),
    deResolved: de.resolvedOptions().locale,
    fr: new Intl.DateTimeFormat('fr-FR', { month: 'long' }).format(jan),
  };
  assert.strictEqual(detail.de, 'Januar');
  assert.strictEqual(detail.deResolved, 'de-DE');
  ok = true;
  console.log(`PASS icu-data ${JSON.stringify(detail)}`);
} catch (err) {
  console.log(`FAIL icu-data: ${err && err.stack || err} ${JSON.stringify(detail)}`);
}
fs.writeFileSync(path.join(filesDir, 'icu-result.json'), JSON.stringify({ ok, detail }, null, 2));
console.log(ok ? 'ICU_OK' : 'ICU_FAILED');
process.exitCode = ok ? 0 : 1;
