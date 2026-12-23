# Patches and their origin

Every patch here was taken from the nodejs-mobile project and trimmed to what
an Android arm64 build needs. This file records, for each patch and each
file in `mobile-src/`, where it came from, under which licence, and what
node-android changed.

## Where the recipe came from

The patch series has this history:

1. **janeasystems/nodejs-mobile**: the original Node.js for mobile, by Janea
   Systems (Jaime Bernardo and others). MIT, as Node.js.
2. **nodejs-mobile/nodejs-mobile**: its community successor (Andre Staltz and
   others). The later series also draws on the Acurast v24.5.0 port and
   heylogin's small-ICU branch. MIT.
3. **digidem/nodejs-mobile**, branch `recipe`: Gregor MacLennan (Awana
   Digital) turned the fork into the recipe form used here (pinned tag,
   patch series, overlay, tree hash). Each patch's `Co-authored-by:` lines
   name the earlier authors whose work survives in it. The project states
   its patches and tooling are offered under Node's MIT terms.
4. **fogtape/nodejs-mobile**, branch `recipe`, commit `d4aedf536d`: a copy of
   the digidem recipe (taken at digidem commit `de44804`) moved to Node.js
   v24.22.1, with a "lite" variant added. node-android was taken from this
   copy because its patches are known to apply to v24.22.1. Its LICENSE is
   Node's MIT licence.

Some build hunks are backports of
[nodejs/node#57748](https://github.com/nodejs/node/pull/57748) (Node.js, MIT);
they carry a comment naming that pull request.

All of it is MIT licensed, the same as Node.js, so it can be used here.
Every patched file stays under Node.js's own licence.

## The patches

In apply order (`patches/series`). "Removed" lists what node-android took out
of the patch as it came from fogtape; everything removed was iOS-only or
belonged to fogtape's lite variant, and none of it changes an Android arm64
build except where said.

| Patch | What it does | Origin | Removed by node-android |
|---|---|---|---|
| `build-Android-toolchain-wrapper-android_configure.py.patch` | Android configure wrapper: host compiler for host tools, NDK sysroot for gyp, shared library with English-only ICU and without the inspector or amaro, no tree-mutating `patch -f` step | nodejs-mobile line (MacLennan; Bernardo, Staltz, Samól, Breitmoser) | iOS `--dest-os` and `--ios-simulator` in `configure.py`; lite flavor switch; sccache wrap (replaced by an opt-in ccache wrap); configure failure now stops the script |
| `build-Android-platform-settings-in-common.gypi.patch` | build-id and section garbage collection on Android; host `-m32`/`-m64` (nodejs/node#57748) | nodejs-mobile line (MacLennan; Bernardo, Staltz, Samól, Matos) | all iOS xcode settings and conditions |
| `build-Android-targets-in-node.gyp-node.gypi.patch` | no cctest or openssl CLI on Android; `NODE_MOBILE` define | nodejs-mobile line (MacLennan; Bernardo, Staltz, Samól) | iOS framework linking and conditions; the WebAssembly polyfill source |
| `build-v8-Android-host-target-settings-in-v8.gyp.patch` | host/target split for mksnapshot and torque, libatomic, NDK cpufeatures, GN scrape fixes for Maglev/TurboFan off (nodejs/node#57748 in part) | nodejs-mobile line (MacLennan; Bernardo, Staltz, Samól, DiamondYuan) | iOS host settings in `toolchain.gypi`; `ios` in the x64 trap handler source list |
| `src-POSIX-credentials-on-Android-API-21-and-later.patch` | turns on `process.getuid()` and friends for Android API 21+ | nodejs-mobile line (MacLennan; Bernardo) | iOS tty guard in `node.cc` |
| `src-guard-POSIX-credential-APIs-on-Android.patch` | leaves out setuid/setgid/setgroups; `getgrnam` shim; honours embedder environment variables | nodejs-mobile line (MacLennan; Bernardo, Staltz) | nothing |
| `src-skip-unclonable-env-vars-on-Android.patch` | Worker environment clone skips variables bionic strips | nodejs-mobile line (MacLennan; Bernardo) | nothing |
| `src-expose-the-mobile-version-key-in-metadata.patch` | adds `process.versions.mobile` | nodejs-mobile line (MacLennan; Bernardo) | nothing |
| `deps-uv-Android-libuv-patches.patch` | `copy_file_range` guard on 32-bit Android; uv.gyp host sources | nodejs-mobile line (MacLennan; Bernardo, Samól) | iOS cpu-frequency guard in `darwin.c` |
| `deps-v8-disable-trap-handler-cross-build-tweaks.patch` | V8 WebAssembly trap handler off; removes upstream's `android-patches/` file; push_registers_asm host/target selection (nodejs/node#57748) | nodejs-mobile line (MacLennan; Bernardo, Staltz, Samól) | iOS page-size change in `platform-posix.cc` |
| `deps-Android-gyp-tweaks-zlib-openssl.patch` | zlib finds `cpu_features.h`; openssl no-asm config for Android x86 | nodejs-mobile line (MacLennan; Bernardo, Staltz, Samól) | nothing |

The "Removed" column also covers comment and commit-message edits that only
reword text about iOS or the lite variant.

## Patches left out

| fogtape patch | Why it is not here |
|---|---|
| `build-gyp-mobile-flavor-handling-in-gyp-generators.patch` | teaches gyp's make and ninja generators about iOS; nothing in it is used by an Android build |
| `src-crypto-mobile-adjustment-in-crypto_context.cc.patch` | iOS system trust store only |
| `deps-cares-guard-sys-random.h-on-iOS.patch` | iOS only |
| `lib-install-a-WebAssembly-polyfill-when-the-engine-h.patch` (and `deps/polywasm`, MIT) | a pure-JS WebAssembly for jitless iOS; Android's V8 has its JIT and real WebAssembly |
| `build-profile-ICU-data-for-danmu_api-lite-runtimes.patch` | fogtape's own; trims ICU data for its lite variant, which node-android does not build |
| `test-mobile-test-harness.patch`, `test-skip-adapt-parallel-and-sequential-tests-for-mo.patch` | adapt Node's own test suite for devices; node-android does not run that suite yet (see below) |
| `doc-build-mobile-notes-and-ignores.patch` | replaces Node's README for nodejs-mobile release tags; not needed |
| `ci-remove-upstream-only-workflows-and-config.patch` | removes Node's workflows from materialized release tags; node-android never commits a materialized tree, so Node's workflows can never run here |

Nothing was left out for licence reasons. One test file was not taken for
that reason: fogtape's N-API test addon (`crc-native`) is Apache-2.0 code
from holepunchto/crc-native. node-android's smoke test uses its own small
addon instead ([`test/android-smoke/native/addon.c`](../test/android-smoke/native/addon.c)).

## Files in mobile-src/

| File | Origin |
|---|---|
| `src/node_mobile_version.h` | written for node-android (the nodejs-mobile file of the same name had the version typed in by hand; this one derives it from `node_version.h`) |
| `tools/android_build.sh` | rewritten for node-android, after nodejs-mobile's script of the same name: arm64 only, 16 KB page alignment and the compile-for-size flags (`-Oz`, ThinLTO, identical code folding) built in, collects headers and LICENSE |
| `tools/copy_libnode_headers.sh` | rewritten for node-android, after nodejs-mobile's script of the same name |

## Scripts

`scripts/prepare.sh`, `scripts/clone-upstream.sh` and
`scripts/regenerate-patches.py` are from the digidem recipe (through
fogtape), with names and messages changed for node-android.
`scripts/check-recipe.py` is the recipe check from fogtape's
`verify-patches.yml`, moved into a script. The CI workflows and the smoke
test app were written for node-android.

## Rules for patches

- One concern per patch, with a subject prefixed by the area (`build:`,
  `src:`, `deps,v8:`) and a message that says why the change is needed, so
  the next upgrade can tell whether upstream has made it obsolete.
- Edit the source tree and run `scripts/regenerate-patches.py`; do not edit
  the diff in a `.patch` by hand. The header (subject, message,
  `Co-authored-by:` lines) is the exception: edit it in the `.patch` and
  regenerate.
- Keep `Co-authored-by:` lines matching the people whose work is still in
  the diff.
- New files with no upstream counterpart go in `mobile-src/`.

## Not yet done

- Node's own test suite is not run on a device. fogtape and digidem run a
  curated part of it; taking that over means bringing back the two test
  patches above.
- The digidem recipe has moved on to Node v24.24.0. Moving node-android to a
  newer tag is a separate change.
