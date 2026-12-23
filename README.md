# node-android

X-Tech's build of [Node.js](https://nodejs.org) as a library for Android
apps. An app loads `libnode.so` and runs a real Node.js process inside
itself, with the standard library (including `node:sqlite`) and support
for native N-API addons.

| | |
|---|---|
| Node.js | v24.22.1 (official release tag) |
| Android ABI | `arm64-v8a`, 16 KB page aligned |
| Minimum Android | API 24 (Android 7.0) |
| Build identity | `process.versions.mobile`, e.g. `"24.22.1-2"` |
| Left out | ICU data for languages other than English, the inspector, the bundled TypeScript stripper (amaro) |
| Compiled with | `-Oz`, ThinLTO, identical code folding, section garbage collection |

`process.version` is exactly the upstream version. `process.versions.mobile`
is the upstream version plus `-<revision>`, where the revision counts
node-android builds of that Node.js version. It is set in
[`mobile-src/src/node_mobile_version.h`](mobile-src/src/node_mobile_version.h).

### What is left out, and what that means

The library is cut for size, since every phone that runs an X-Tech app
carries it:

- **English-only ICU** (`--with-intl=small-icu`). `Intl` and
  `toLocaleString()` format English fully; any other locale falls back to
  English without an error. Full ICU data can still be loaded at start
  without rebuilding: pass `--icu-data-dir=<dir>` (or set `NODE_ICU_DATA`)
  to a directory holding the full `icudt<N>l.dat` for the same ICU version
  (`process.versions.icu`). The smoke test checks this; the library itself
  does not ship that file.
- **No inspector** (`--without-inspector`): no `node:inspector` module and no
  `--inspect`, so no remote debugging of a daemon on a phone.
- **No TypeScript type stripping** (`--without-amaro`): Node cannot run
  `.ts` files directly; ship plain JavaScript.
- **Built for size**: `-Oz`, ThinLTO and the linker's identical code
  folding (`--icf=all`), set in
  [`mobile-src/tools/android_build.sh`](mobile-src/tools/android_build.sh).
  JavaScript speed is V8's and does not change; native code is a little
  slower than with `-O3`.

## How it works

This repository does not contain a copy of Node.js. It holds a recipe for
making the Android source tree from an official Node.js release:

| Path | What it is |
|---|---|
| `upstream-base.txt` | the Node.js release tag the recipe starts from |
| `patches/` | changes to Node.js files, one patch per concern; `series` gives the order, `files.map` says which patch owns which file |
| `mobile-src/` | files that do not exist in Node.js at all: the Android build script, the header copy script, the build identity header |
| `expected-tree.txt` | the git tree hash the finished source tree must have |
| `scripts/prepare.sh` | recipe to source tree: clone the tag, apply the patches, copy in `mobile-src/`, check the hash |
| `scripts/regenerate-patches.py` | source tree back to recipe, after you edit files in the tree |
| `scripts/check-recipe.py` | checks that `series`, `files.map` and the patches agree |
| `test/android-smoke/` | a minimal Android app that loads the built library and checks it works |
| `test/shared-runtime/` | a runtime package that holds only the library, and a test app that loads it from there ([results](docs/shared-runtime.md)) |

The tree hash check means the source CI builds is byte for byte the source
whose recipe was reviewed. If a patch applied with drift, a file lost its
executable bit or the tag moved, `prepare.sh` fails.

## Building

Node.js is built in CI ([`build.yml`](.github/workflows/build.yml)); a full
build takes a few hours on a GitHub runner. Each run uploads the artifact
`node-android-arm64-v8a`:

```
lib/arm64-v8a/libnode.so   the library
include/node/              headers for embedding and for N-API addons
LICENSE                    Node.js's licence, with its third-party licences
BUILD-INFO.txt             Node.js version, source tree hash, NDK, sizes
```

To build by hand you need a Linux host, Python 3.12 with `setuptools`,
`clang` for the host tools, the Android NDK (CI uses r27d), and a lot of
time and memory:

```sh
scripts/prepare.sh out                      # makes ./out, a checked source tree
cd out && ./tools/android_build.sh "$ANDROID_NDK_HOME" 24
# result in out/out_android/
```

`NODE_ANDROID_CCACHE=1` makes the build compile through `ccache`.

## Changing the recipe

```sh
scripts/prepare.sh out
# edit files in out/ and commit them there (any commits will do)
scripts/regenerate-patches.py out
```

`regenerate-patches.py` rewrites the patches that own the changed files,
copies new files back into `mobile-src/`, and prints the new tree hash. Put
that hash in `expected-tree.txt` in the same commit. A change to an upstream
file that no patch owns is refused until you add it to `patches/files.map`.

## What is patched, and why

The patches came from the nodejs-mobile project; see
[docs/PATCHES.md](docs/PATCHES.md) for each patch, where it came from and what
node-android changed. In short:

- **Build:** teach Node's configure and gyp files about Android: the NDK
  toolchain, host tools built with the host compiler, a shared `libnode.so`,
  a build-id and section garbage collection, the NDK `cpufeatures` library.
- **Runtime:** POSIX credential calls that Android forbids are left out;
  environment variables set by the app are honoured (upstream ignores them
  because an app process looks privileged); a Worker can still clone the
  environment; `process.versions.mobile` identifies the build.
- **Dependencies:** V8's WebAssembly trap handler stays off on Android, as
  upstream intends; small libuv, zlib and OpenSSL build fixes.

## Tests

- [`verify.yml`](.github/workflows/verify.yml) runs on every pull request:
  the recipe checks, `shellcheck`, `prepare.sh` against a fresh clone of the
  tag, and a configure run (no compile) for Android arm64 that confirms
  `node:sqlite` is on and ICU, the inspector and amaro are configured as
  above.
- [`build.yml`](.github/workflows/build.yml) builds the library, checks it is
  an arm64 ELF with 16 KB aligned segments that exports `node::Start` and the
  N-API functions, and then runs the smoke test app on an Android emulator.
- [`shared-runtime.yml`](.github/workflows/shared-runtime.yml) tests apps
  that load the library from one separate runtime package instead of
  carrying it; see [docs/shared-runtime.md](docs/shared-runtime.md).

The smoke test runs [`smoke.js`](test/android-smoke/app/src/main/assets/smoke.js)
inside the app: it checks `process.version`, opens an in-memory
`node:sqlite` database and queries it, writes and reads a file in the app's
files directory, connects a client to a TCP server on `127.0.0.1`, sends and
receives UDP on `127.0.0.1`, sends a UDP broadcast to `255.255.255.255`,
joins the multicast group `224.0.0.251`, completes a TLS handshake between a
server and a client on `127.0.0.1` with a self-signed certificate made for the
run, formats an English date and checks another locale falls back, and loads
a small N-API addon built against the library. A second run,
[`icu.js`](test/android-smoke/app/src/main/assets/icu.js), starts Node with
`--icu-data-dir` pointing at the full ICU data file and checks German month
names format. [`make-test-assets.sh`](test/android-smoke/make-test-assets.sh)
makes the certificate and fetches that data file, checked by hash.

GitHub's runners are x86_64, so the emulator is an x86_64 Android 14 image
that runs the arm64 app through Google's ARM translation layer. That shows
the library loads and works in an app, but not how it behaves with 16 KB
pages or at native speed. Those need a real arm64 phone. The Android 11
image is not used: its older translator stops with `SIGILL` on some AdvSIMD
instructions (it did in `Intl.NumberFormat`) that arm64 phones run.

## Licence

The recipe, scripts and test app are MIT licensed; see [LICENSE](LICENSE).
Node.js is MIT licensed and bundles third-party code under its own terms;
its `LICENSE` file is shipped with every build. Credits for the patches are
in [NOTICE](NOTICE).
