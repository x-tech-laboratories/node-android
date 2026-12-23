'use strict';
// Smoke test run inside the Android app by libnode.so.
// argv: smoke.js <files_dir> <addon_path> <expected_node_version>
const assert = require('node:assert');
const dgram = require('node:dgram');
const fs = require('node:fs');
const net = require('node:net');
const path = require('node:path');
const tls = require('node:tls');

const [filesDir, addonPath, expectedVersion] = process.argv.slice(2);
const results = {};

// Resolves with whether a message arrived on the socket within ms.
function received(socket, ms) {
  return new Promise((resolve) => {
    const timer = setTimeout(() => resolve(false), ms);
    socket.once('message', () => { clearTimeout(timer); resolve(true); });
  });
}

function bound(socket, port, address) {
  return new Promise((resolve, reject) => {
    socket.once('error', reject);
    socket.bind(port, address, () => { socket.off('error', reject); resolve(); });
  });
}

function sent(socket, data, port, address) {
  return new Promise((resolve, reject) => {
    socket.send(data, port, address, (err) => (err ? reject(err) : resolve()));
  });
}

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

  // UDP, broadcast and multicast are what X-App's sync uses to find peers on
  // the local network. Broadcast and multicast are checked to bind, join and
  // send without an error; whether the emulator loops the datagram back is
  // only recorded.
  await check('udp', async () => {
    const server = dgram.createSocket('udp4');
    const client = dgram.createSocket('udp4');
    try {
      await bound(server, 0, '127.0.0.1');
      const { port } = server.address();
      const echo = new Promise((resolve) => server.once('message', (msg) => resolve(msg.toString())));
      await sent(client, 'ping', port, '127.0.0.1');
      assert.strictEqual(await echo, 'ping');
      return { port };
    } finally {
      server.close();
      client.close();
    }
  });

  await check('udp-broadcast', async () => {
    const socket = dgram.createSocket({ type: 'udp4', reuseAddr: true });
    try {
      await bound(socket, 0);
      socket.setBroadcast(true);
      const { port } = socket.address();
      const back = received(socket, 1000);
      await sent(socket, 'hello', port, '255.255.255.255');
      return { port, loopedBack: await back };
    } finally {
      socket.close();
    }
  });

  await check('udp-multicast', async () => {
    const group = '224.0.0.251';
    const socket = dgram.createSocket({ type: 'udp4', reuseAddr: true });
    try {
      await bound(socket, 0);
      socket.addMembership(group);
      socket.setMulticastTTL(1);
      const { port } = socket.address();
      const back = received(socket, 1000);
      await sent(socket, 'hello', port, group);
      const loopedBack = await back;
      socket.dropMembership(group);
      return { group, port, loopedBack };
    } finally {
      socket.close();
    }
  });

  // A self-signed certificate made by the CI job for this test (assets/tls).
  await check('tls', () => new Promise((resolve, reject) => {
    const key = fs.readFileSync(path.join(filesDir, 'tls', 'key.pem'));
    const cert = fs.readFileSync(path.join(filesDir, 'tls', 'cert.pem'));
    const server = tls.createServer({ key, cert }, (socket) => socket.pipe(socket));
    server.on('error', reject);
    server.listen(0, '127.0.0.1', () => {
      const { port } = server.address();
      const client = tls.connect({ host: '127.0.0.1', port, ca: cert, servername: 'localhost' }, () => {
        if (!client.authorized) {
          reject(new Error(`not authorized: ${client.authorizationError}`));
          return;
        }
        client.write('ping');
      });
      client.on('error', reject);
      client.on('data', (data) => {
        const info = { port, protocol: client.getProtocol(), cipher: client.getCipher().name };
        client.end();
        server.close();
        if (data.toString() === 'ping') resolve(info);
        else reject(new Error(`echo returned ${data}`));
      });
    });
  }));

  // English-only ICU: English formats fully, any other locale falls back to
  // English without throwing.
  await check('intl', () => {
    // Each step is logged first, so a crash inside ICU shows where it was.
    const step = (text) => console.log(`  intl: ${text}`);
    const jan = new Date(2026, 0, 1);
    step('en-US DateTimeFormat');
    const en = new Intl.DateTimeFormat('en-US', { month: 'long' }).format(jan);
    assert.strictEqual(en, 'January');
    step('en-US NumberFormat');
    assert.strictEqual(new Intl.NumberFormat('en-US').format(1234.5), '1,234.5');
    step('de-DE DateTimeFormat');
    const de = new Intl.DateTimeFormat('de-DE', { month: 'long' });
    step('de-DE format');
    const deText = de.format(jan);
    step('de-DE resolvedOptions');
    assert.strictEqual(typeof deText, 'string');
    return {
      icu: process.versions.icu,
      en,
      de: deText,
      deResolved: de.resolvedOptions().locale,
      deSupported: Intl.DateTimeFormat.supportedLocalesOf(['de-DE']),
    };
  });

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
