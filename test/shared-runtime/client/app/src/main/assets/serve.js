'use strict';
// Keeps Node running inside the app so the host script can update the runtime
// package or measure memory meanwhile. Every second it writes
// heartbeat.json: the time, which runtime files are mapped (libnode.so, or
// the runtime APK), and the memory of those mappings from /proc/self/smaps.
// argv: serve.js <files_dir> <hold_seconds>
const fs = require('node:fs');
const net = require('node:net');
const path = require('node:path');
const { DatabaseSync } = require('node:sqlite');

const [filesDir, holdSeconds] = process.argv.slice(2);
const stopFile = path.join(filesDir, 'stop');
const beatFile = path.join(filesDir, 'heartbeat.json');
const deadline = Date.now() + Number(holdSeconds || 120) * 1000;

function libnode() {
  const paths = new Set();
  const mem = { rssKb: 0, pssKb: 0, sharedCleanKb: 0, privateCleanKb: 0, privateDirtyKb: 0 };
  const keys = { Rss: 'rssKb', Pss: 'pssKb', Shared_Clean: 'sharedCleanKb',
                 Private_Clean: 'privateCleanKb', Private_Dirty: 'privateDirtyKb' };
  let inLib = false;
  for (const line of fs.readFileSync('/proc/self/smaps', 'utf8').split('\n')) {
    if (/^[0-9a-f]+-[0-9a-f]+ /.test(line)) {
      // libnode.so as a file, or the runtime's APK when it is mapped from inside it.
      inLib = line.includes('libnode.so') || line.includes('noderuntime');
      if (inLib) paths.add(line.replace(/^(\S+\s+){5}/, '').trim());
      continue;
    }
    if (!inLib) continue;
    const m = /^(\w+):\s+(\d+) kB/.exec(line);
    if (m && keys[m[1]]) mem[keys[m[1]]] += Number(m[2]);
  }
  return { paths: [...paths], mem };
}

const server = net.createServer((s) => s.pipe(s)).listen(0, '127.0.0.1');
let beats = 0;
const timer = setInterval(() => {
  // Real work each beat, so a broken mapping would show up here.
  const db = new DatabaseSync(':memory:');
  const { n } = db.prepare('SELECT 40 + 2 AS n').get();
  db.close();
  beats += 1;
  const beat = { t: Date.now(), beats, pid: process.pid, sqlite: n,
                 version: process.version, mobile: process.versions.mobile,
                 rssKb: Math.round(process.memoryUsage().rss / 1024), libnode: libnode() };
  fs.writeFileSync(beatFile + '.tmp', JSON.stringify(beat));
  fs.renameSync(beatFile + '.tmp', beatFile);
  if (fs.existsSync(stopFile) || Date.now() > deadline) {
    clearInterval(timer);
    server.close();
    console.log(`SERVE_DONE after ${beats} beats`);
  }
}, 1000);
