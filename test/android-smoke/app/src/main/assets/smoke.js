'use strict';
// Smoke test run inside the Android app by libnode.so.
// argv: smoke.js <files_dir> <addon_path> <expected_node_version>
const assert = require('node:assert');
const fs = require('node:fs');
const net = require('node:net');
const path = require('node:path');

const [filesDir, addonPath, expectedVersion] = process.argv.slice(2);
const results = {};

async function check(name, fn) {
  try {
    results[name] = { ok: true, detail: await fn() };
    console.log(`PASS ${name}`);
  } catch (err) {
    results[name] = { ok: false, detail: String(err && err.stack || err) };
    console.log(`FAIL ${name}: ${err && err.stack || err}`);
  }
}

async function main() {
  await check('version', () => {
    assert.strictEqual(process.version, expectedVersion);
    assert.strictEqual(process.platform, 'android');
    assert.strictEqual(process.arch, 'arm64');
    const mobile = process.versions.mobile;
    assert.match(mobile, new RegExp(`^${process.version.slice(1).replace(/\./g, '\\.')}-\\d+$`));
    return { version: process.version, mobile, sqlite: process.versions.sqlite };
  });

  await check('sqlite', () => {
    const { DatabaseSync } = require('node:sqlite');
    const db = new DatabaseSync(':memory:');
    db.exec('CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT)');
    const insert = db.prepare('INSERT INTO t (name) VALUES (?)');
    insert.run('alpha');
    insert.run('beta');
    const rows = db.prepare('SELECT id, name FROM t ORDER BY id').all();
    assert.deepStrictEqual(rows.map((r) => r.name), ['alpha', 'beta']);
    const { n } = db.prepare('SELECT count(*) AS n FROM t').get();
    assert.strictEqual(n, 2);
    db.close();
    return { rows: rows.length };
  });

  await check('fs', () => {
    const file = path.join(filesDir, 'smoke-fs.txt');
    const text = `node-android ${Date.now()}`;
    fs.writeFileSync(file, text);
    assert.strictEqual(fs.readFileSync(file, 'utf8'), text);
    fs.unlinkSync(file);
    return { file };
  });

  await check('tcp', () => new Promise((resolve, reject) => {
    const server = net.createServer((socket) => socket.pipe(socket));
    server.on('error', reject);
    server.listen(0, '127.0.0.1', () => {
      const { port } = server.address();
      const client = net.connect(port, '127.0.0.1', () => client.write('ping'));
      client.on('error', reject);
      client.on('data', (data) => {
        client.end();
        server.close();
        if (data.toString() === 'ping') resolve({ port });
        else reject(new Error(`echo returned ${data}`));
      });
    });
  }));

  await check('napi', () => {
    const mod = { exports: {} };
    process.dlopen(mod, addonPath);
    assert.strictEqual(mod.exports.add(2, 3), 5);
    assert.throws(() => mod.exports.add('x'), TypeError);
    return { addon: path.basename(addonPath) };
  });

  const ok = Object.values(results).every((r) => r.ok);
  fs.writeFileSync(path.join(filesDir, 'smoke-result.json'),
                   JSON.stringify({ ok, results }, null, 2));
  console.log(ok ? 'SMOKE_OK' : 'SMOKE_FAILED');
  process.exitCode = ok ? 0 : 1;
}

main().catch((err) => {
  console.log(`SMOKE_FAILED ${err && err.stack || err}`);
  process.exitCode = 1;
});
