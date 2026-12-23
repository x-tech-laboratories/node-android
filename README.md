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
| `runtime/build-apk.sh` | builds the X-Tech Node runtime package (below) |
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

## The X-Tech Node runtime package

X-Tech apps do not each carry `libnode.so`. One package on the phone holds it,
and every app loads Node.js from there, the way apps share Android System
WebView ([why, and what was tested](docs/shared-runtime.md)).

| | |
|---|---|
| Name in the app list | X-Tech Node runtime |
| Package id | `com.xtechlaboratories.noderuntime` |
| Holds | `lib/arm64-v8a/libnode.so` (stripped) and `lib/arm64-v8a/libc++_shared.so`, stored uncompressed and 16 KB aligned; `assets/LICENSE` (Node.js's licence) and `assets/BUILD-INFO.txt` |
| Has | no code (`android:hasCode="false"`), no activity or launcher icon, no other components, no permissions |
| Signed with | the X-Tech release key, the same as every X-Tech app |
| Signer certificate SHA-256 | `744e1b3d45b346a1778f4af06291cb7489782e39e5907934354b211f3bfddbb7` |
| Meta-data | `nodeandroid.NODE_VERSION` (e.g. `v24.22.1`), `nodeandroid.NODE_MAJOR` (`24`), `nodeandroid.NAPI_VERSION` (`10`) |

### Releases

[`build.yml`](.github/workflows/build.yml) builds the package on every run
with [`runtime/build-apk.sh`](runtime/build-apk.sh) (`aapt2`, `zipalign -P 16`,
`apksigner`; no Gradle), and checks it on an emulator with the shared runtime
test app: the app finds it, accepts its signer and version, loads `libnode.so`
from inside its APK and passes the smoke script.

A push to `main` publishes it as the latest
[GitHub release](https://github.com/x-tech-laboratories/node-android/releases)
when the package's contents changed, following the X-Tech Application
Standard's naming:

- tag and version name `v<node version>.<run>`, e.g. `v24.22.1.57` (version
  name `24.22.1.57`), so every release reads as newer to Obtainium;
- `versionCode` is the Build workflow's run number, so it rises with every
  release, also across Node.js upgrades. Do not rename `build.yml`: that
  restarts the count, and Android would refuse the next release as a
  downgrade;
- the APK is always named `x-tech-node-runtime.apk`, so the newest is always at
  <https://github.com/x-tech-laboratories/node-android/releases/latest/download/x-tech-node-runtime.apk>.

**Only when the contents change.** Phones should not download the same
Node.js again because a document changed. Before publishing, the release job
runs [`runtime/payload.sh`](runtime/payload.sh) on the new APK and on the
latest release's `x-tech-node-runtime.apk` and compares the results: the
SHA-256 of `lib/arm64-v8a/libnode.so`, `lib/arm64-v8a/libc++_shared.so`,
`assets/LICENSE`, and of the decoded `AndroidManifest.xml` (with its
meta-data) without `versionCode`, `versionName` and the SDK it was linked
against. The signature, the version and `assets/BUILD-INFO.txt` (which names
the recipe commit) change on every run and are not compared. Same payload:
no release; different, or no earlier release: publish. The job summary says
which. Every run also builds the APK a second time with another version and
checks the payload is the same, so the comparison can skip at all.

Pull requests build and check the package too, signed with a throwaway key,
and never publish. A push to `main` without the signing secrets
(`ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`,
the organization's) fails, and so does one signed with any other key.

### Using it from an app

[`NodeRuntime.java`](test/shared-runtime/client/app/src/main/java/nodeandroid/sharedtest/NodeRuntime.java)
in the test app does all of this; an X-Tech app does the same.

1. **See the package.** From Android 11 an app sees other packages only when
   it names them. In the app's manifest:

   ```xml
   <queries>
     <package android:name="com.xtechlaboratories.noderuntime" />
   </queries>
   ```

2. **Find it.** `getPackageInfo("com.xtechlaboratories.noderuntime",
   GET_META_DATA | GET_SIGNING_CERTIFICATES)` (`GET_SIGNATURES` before
   Android 9). Not found means not installed: show the install screen.
3. **Check the signer first.** On Android 9 and later,
   `PackageManager.hasSigningCertificate(pkg, digest, CERT_INPUT_SHA256)`
   with the certificate SHA-256 above, compiled into the app; before that,
   compare SHA-256 of the single `signatures[0]`. Anything else is not the
   runtime: refuse it and load nothing from it.
4. **Check the version.** `versionCode` must be at least the oldest the app
   was built and tested against (the run number of that release). Then the
   meta-data: `NODE_MAJOR` must be the major the app's JavaScript and native
   addons were built for, and `NAPI_VERSION` at least the N-API version its
   addons need. Too old or a different major: show the update screen.
5. **Load it.** With `applicationInfo.sourceDir` of the runtime:

   ```java
   String lib = info.sourceDir + "!/lib/arm64-v8a/";
   System.load(lib + "libc++_shared.so");
   System.load(lib + "libnode.so");
   System.loadLibrary("myglue"); // the app's own JNI code, DT_NEEDED libnode.so
   ```

   The libraries are loaded from inside the APK, never copied. Then start
   Node with `node::Start()` from the app's own JNI code. Node starts once per
   process.

When the runtime is updated while an app has it loaded, the app keeps running
on the old copy, and its next start loads the new one (tested, see
[docs/shared-runtime.md](docs/shared-runtime.md)). An app that should switch
sooner can watch `ACTION_PACKAGE_REPLACED` for the runtime and restart its
Node service at a quiet moment.

### Adding it to Obtainium

A user adds the package to [Obtainium](https://github.com/ImranR98/Obtainium)
once, and Obtainium keeps it up to date like any X-Tech app:

- in Obtainium, **Add app**, paste
  `https://github.com/x-tech-laboratories/node-android` and add it; or
- open `obtainium://add/https://github.com/x-tech-laboratories/node-android`
  on the phone (for example from an app's install screen). Obtainium handles
  `obtainium://add/<url>` and `obtainium://add?url=<url>` by opening its Add
  app page with that URL. A web page or GitHub cannot link to an
  `obtainium://` address directly; Obtainium's own redirect page can:
  <https://apps.obtainium.imranr.dev/redirect?r=obtainium://add/https://github.com/x-tech-laboratories/node-android>.

The repository's releases hold only this one APK, so Obtainium needs no
filter.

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
