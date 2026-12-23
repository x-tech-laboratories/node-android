# One Node.js runtime package for many apps

Can several Android apps share one installed copy of `libnode.so`, the way
apps share Android System WebView, instead of each app carrying its own
95 MB library? This page records what was tested, on which Android
versions, and what is only reading of documentation. The test lives in
[`test/shared-runtime/`](../test/shared-runtime) and runs in the
[Shared runtime workflow](../.github/workflows/shared-runtime.yml).

**Short answer:** yes. An app built without `libnode.so` found a separate
runtime package, checked its signer and version, loaded `libnode.so` from it
and passed the full smoke test, on every emulator image that can run arm64
code (API 30, 31, 32, 34, 35 and 36, that is Android 11 to 16; the API 33
image cannot run arm64 code). No linker namespace rule or SELinux rule got in the
way. The recommended way is the simplest one (way A below).

## What was built

**Runtime package** (`build-runtime.sh`), package id
`com.xtechlaboratories.noderuntime` (the package id the real runtime package uses; see the README):

- holds only `lib/arm64-v8a/libnode.so` (stripped) and
  `lib/arm64-v8a/libc++_shared.so` (from the NDK; `libnode.so` needs it),
  plus Node's `LICENSE` as an asset;
- no code (`android:hasCode="false"`), no activities, services, receivers or
  providers, no permissions;
- says what it carries: `versionCode`, and `<meta-data>`
  `nodeandroid.NODE_VERSION` (`v24.22.1`), `nodeandroid.NODE_MAJOR` (`24`),
  `nodeandroid.NAPI_VERSION` (`10`);
- built straight with `aapt2`, `zipalign -P 16` and `apksigner`, in several
  packagings (see the ways below).

**Test app** (`client/`), built without `libnode.so` or `libc++_shared.so`
(the workflow fails if either is in the APK). It carries only the smoke app's
JNI glue (`libsmoke.so`, which has `DT_NEEDED libnode.so`) and its N-API
addon. `NodeRuntime.java` does the work an X-app would do:

1. find the runtime package (`<queries><package .../></queries>` in the
   manifest, needed from Android 11);
2. check its signing certificate against a SHA-256 compiled into the app
   (`PackageManager.hasSigningCertificate(..., CERT_INPUT_SHA256)` on
   Android 9+, the single `signatures[]` entry before that);
3. check `versionCode` against the oldest the app accepts, and the Node major
   and N-API version from the meta-data;
4. load `libc++_shared.so`, then `libnode.so`, from the runtime, then its own
   glue, and run the smoke script (`process.version`, `node:sqlite`, files in
   the app's own files directory, TCP on `127.0.0.1`, the N-API addon).

The runtime and the app are signed with **different keys** in the test. They
do not need the same key: the app pins the runtime's certificate digest.

## Where it was run

GitHub's runners are x86_64, so the tests run on `google_apis` x86_64
emulator images, where Google's ARM translation (`libndk_translation`) runs
arm64 code. Whether an image has it shows in `ro.product.cpu.abilist`:

| API | Android | arm64 translation | tested |
|---|---|---|---|
| 24 | 7.0 | no (`x86_64,x86`) | no: see "Oldest versions" |
| 26 | 8.0 | no | no |
| 28 | 9 | no | no |
| 29 | 10 | no | no |
| 30 | 11 | yes (ndk_translation 0.2.2) | yes, with one limit (below) |
| 31 | 12 | yes | yes |
| 32 | 12L | yes | yes |
| 33 | 13 | **no** (`x86_64` only) | no |
| 34 | 14 | yes | yes |
| 35 | 15 | yes | yes |
| 36 | 16 | yes | yes |

So newer x86_64 images do still translate arm64, except the API 33 image.
All images had 4 KB pages and SELinux enforcing.

**API 30 limit:** the smoke test passes, but Node kept running for more than
a few seconds dies with `Fatal signal 4 (SIGILL)` in a `V8Worker` thread
under that image's old translator. That is the translator, not the shared
runtime (an app with its own copy of the library would hit the same), and it
means the update and memory tests could not run on API 30. Since the smoke
script also checks `Intl.NumberFormat`, the translator stops it there too
(`SIGILL` in its AdvSIMD decoder), so on API 30 the smoke step is recorded
but no longer required.

**Oldest versions:** no x86_64 image before API 30 runs arm64 code, and
GitHub's arm64 runners (`ubuntu-24.04-arm`) cannot help either: they have
no `/dev/kvm`, and the emulator action finds no Android SDK and no emulator
package for a Linux arm64 host there (tried for API 24 and 29). So Android 7
to 10 are **not tested**. Ways to cover them, none started:

- a real arm64 phone or a device farm running Android 7 to 10;
- a `libnode.so` built for x86_64 only for tests, which the API 24 to 29
  x86_64 images run natively. That tests the loading mechanism (namespaces,
  SELinux, package manager), not the arm64 library itself, and costs one
  more cold Node build of more than two hours.

Everything below is "verified" only on these emulators, under translation.
A real arm64 phone was not used.

## 1. The runtime package installs and shows no icon

Verified on API 30, 31, 32, 34, 35, 36: the runtime installs with
`adb install`, has no launcher activity, and `LauncherApps.getActivityList()`
returns nothing for it, so a launcher shows no icon, not even the synthetic
"app details" icon that Android 10+ can add for an app without a launcher
activity. Android documents that it leaves that icon out for an app with no
components and no permissions, which is what the runtime is. The test app
itself (INTERNET permission, no activity) also got no entry on these
images, so the rule on them is narrower than documented; why was not
looked into.

## 2. Ways to load the library

| Way | How | Result |
|---|---|---|
| **A. extracted** | runtime with `android:extractNativeLibs="true"`; app reads `getApplicationInfo(pkg).nativeLibraryDir` (through `getPackageInfo`) and calls `System.load()` on the absolute paths | **works** on API 30, 31, 32, 34, 35, 36 |
| **B. in the APK** | runtime with stored, 16 KB aligned libraries (`extractNativeLibs="false"`); app calls `System.load("<sourceDir>!/lib/arm64-v8a/libnode.so")` | **works** on API 30, 31, 32, 34, 35, 36 |
| **C. package context** | `createPackageContext(pkg, CONTEXT_INCLUDE_CODE \| CONTEXT_IGNORE_SECURITY)`, then the runtime's class loader `findLibrary("node")` gives the path, which the app loads with `System.load()` | **works** on the same versions, for both packagings; but the app is killed whenever the runtime updates (point 4) |
| **D. static shared library** | runtime declares `<static-library>` (with `android:multiArch="true"` and stored libraries), app declares `<uses-static-library>` with version and certificate digest; the system puts the library's APK on the app's path and `System.loadLibrary("node")` finds it | **works** on API 30, 31, 32, 34, 35, 36, with conditions (below) |
| D'. `<library>` / `<uses-library>` | runtime declares a dynamic shared library | **not possible**: installs, but the declaration is ignored for a non-system app (`pm list libraries` does not list it), verified API 30-36 |

In ways A to C the libraries are loaded into the app's own class loader
namespace, so the glue's `DT_NEEDED libnode.so` resolves by soname to the
library already loaded, and the N-API addon's too. The app namespace allows
paths under `/data`, and SELinux lets an app map and execute another app's
installed code (`apk_data_file`), as it must for WebView. No linker error and
no SELinux denial for the test app (`untrusted_app`) was logged in any run.
The W^X rule for apps targeting Android 10+ forbids executing files from the
app's own writable data directory; it does not apply here, since the
library stays in the runtime's read-only install directory.

**Way D, what the package manager enforces** (verified API 30-36 unless
noted):

- a static library with native code must say `android:multiArch="true"`,
  or the install fails with `INSTALL_FAILED_INTERNAL_ERROR: ... Shared
  library with native libs must be multiarch`;
- on API 35 and 36 it must also carry libraries for **every ABI the device
  runs natively**: the arm64-only library was refused on the x86_64 emulator
  (`The multiArch app's native libs don't support all the natively supported
  ABIs of the device`). The test then adds placeholder x86_64 files, which
  are never loaded. On a phone this means the runtime must carry
  `armeabi-v7a` too wherever the phone also runs 32-bit code (our reading);
  API 30, 31, 32 and 34 accepted arm64 only;
- an app that uses the library cannot be installed without it:
  `INSTALL_FAILED_MISSING_SHARED_LIBRARY`;
- version 11 installs beside version 10; the library cannot be uninstalled
  while an app uses it (`DELETE_FAILED_USED_SHARED_LIBRARY`); the version no
  app uses can be;
- `PackageManager.getSharedLibraries()` does not list the library to the app
  using it; the app finds its APK in `ApplicationInfo.sharedLibraryFiles`.

Loading the library through the runtime's class loader itself (calling
`System.loadLibrary` from code inside the runtime) was not tried: the library
would land in the runtime's namespace, where the app's glue cannot link to
it. Way C only borrows the class loader to find the path. (Reading of how
the linker namespaces work; not verified.)

## 3. Runtime missing, too old, or not ours

The app reports one state and never crashes. Verified on API 30, 31, 32,
34, 35, 36:

| Case | How it was made | App reports |
|---|---|---|
| not installed | runtime uninstalled | `NOT_INSTALLED` (`NameNotFoundException`; also what an app without the `<queries>` entry would see on Android 11+) |
| wrong signer | same package id, signed with another key | `WRONG_SIGNER`, with the signer's digest |
| too old | `versionCode` 5, app needs 10 | `TOO_OLD` |
| wrong Node | meta-data `NODE_MAJOR` 25, app needs 24 | `INCOMPATIBLE` |

The signer is checked first, so nothing a stranger's package says is trusted.
Android itself does not stop someone else from installing a package with the
same id on a phone that has none; the certificate check is what makes
loading safe. With way D the system does that check at install time instead.

## 4. Versions and updates

**Proposed agreement between an app and the runtime:**

- The runtime's `versionCode` only goes up. Each app has a minimum
  `versionCode` it needs, and refuses an older runtime (`TOO_OLD`, then sends
  the user to update it).
- `NODE_MAJOR` must equal the major the app was built for. The JNI glue
  calls `node::Start(int, char**)`, a C++ symbol; it has kept the same
  signature for years, but a new Node major also changes JavaScript
  behaviour, so a major change is a deliberate step: the runtime moves to the
  new major only after the apps that need it say they support it (a
  `NODE_MAJOR` list, or a second runtime package per major, if two majors
  must live side by side).
- `NAPI_VERSION` must be at least what the app's native addons need. N-API
  is stable across Node majors, so addons do not pin the major.

**What an update does to a running app** (`adb install -r` of runtime
version 11 while the app runs Node from version 10, with Node doing work
every second). Verified on API 31, 32, 34, 35, 36:

| Way | Running app | Next start |
|---|---|---|
| A. extracted | **keeps running** on the old library: its mapping shows the deleted old file (`.../lib/arm64/libnode.so (deleted)`) and Node keeps working | loads version 11 |
| B. in the APK | **keeps running** on the deleted old APK (`base.apk (deleted)`) | loads version 11 |
| C. package context | **killed** by the system: `Killing <pid>:nodeandroid.sharedtest/... : stop com.xtechlaboratories.noderuntime due to installPackageLI` | loads version 11 |
| D. static library | not tried while running. A new version installs **beside** the old one (both are kept); the app stays bound to the exact version it was built for until the app itself is updated |

With A or B nothing breaks, but the app runs the old Node until it restarts.
If the app should restart on an update, way C does that with no extra code;
otherwise the app can watch `ACTION_PACKAGE_REPLACED` for the runtime and
restart its Node service at a quiet moment.

## 5. Store rules

**Google Play**, [Device and Network Abuse policy](https://support.google.com/googleplay/android-developer/answer/16273414)
(read 2026-12-23). Verified from the text: an app "may not modify, replace,
or update itself" by any way other than Google Play's update mechanism, and
"Likewise, an app may not download executable code (such as dex, JAR, .so
files) from a source other than Google Play." Code run in a virtual machine
or interpreter with indirect access to Android APIs (such as JavaScript in a
webview) is exempt. Installing other apps needs the user's prior consent.
The page says nothing about apps that depend on another installed app.

Our reading, not verified with Google: an app that loads `libnode.so` from a
runtime package that itself came from Google Play does not download code
from outside Google Play, so it fits the rule; the same app loading a
runtime that came from elsewhere (sideloaded, F-Droid) could be read as
running code from outside Google Play. Asking the user to install the runtime
from the store, rather than installing it for them, also keeps clear of the
consent rule. Whether Google Play accepts a third-party `<static-library>`
package (way D) was not found in any public documentation; Google uses the
mechanism for its own Chrome and WebView library.

**F-Droid**, [Inclusion Policy](https://f-droid.org/docs/Inclusion_Policy/)
and [Anti-Features](https://f-droid.org/docs/Anti-Features/) (read
2026-12-23). Verified from the text: "Applications must not download
additional executable binary files (e.g. add-ons, auto-updates, etc.)"
without opt-in; everything must build from source with a free toolchain.
The `NonFreeDep` anti-feature "is applied to apps that require things that
are not Free Software in order to run", for example software "already being
installed on your device".

Our reading: depending on a free (MIT) runtime package is not an
anti-feature, as long as the runtime is in F-Droid too. F-Droid would have to
build the runtime itself from this recipe, a build of more than two hours;
whether its build servers accept that was not checked.

## Sizes and memory

Measured in CI (bytes, or kB as `du` and the kernel report them):

| What | Size |
|---|---|
| `libnode.so` stripped / `libc++_shared.so` | 94,729,336 / 1,794,776 B |
| runtime APK, libraries compressed (way A) | 34,292,334 B download |
| runtime APK, libraries stored (ways B, D) | 96,567,918 B download |
| runtime installed, way A | 127,796 kB on disk (APK plus 94,292 kB unpacked) |
| runtime installed, way B | 94,336 kB on disk |
| test app APK without Node | 41,880 B |

Way A downloads a third of the bytes but uses a third more disk; way B
downloads more and uses less. (Google Play compresses downloads itself, so
the download size of way B from the store would be closer to way A's; not
measured.)

Memory, with Node loaded and idle in the test app, verified on API 31, 34,
35, 36 (`dumpsys meminfo`, and `/proc/self/smaps` read from inside Node):

- the runtime's mappings (`libnode.so` and `libc++_shared.so`) take about
  38-40 MB resident;
- **two apps on the same runtime share those pages**: with a second app
  running, each one's mappings show 36-39 MB `Shared_Clean` and a PSS of
  about 20-21 MB, half of what one app alone is charged;
- the whole test app had a TOTAL PSS of 278-291 MB and TOTAL RSS of
  422-440 MB. That includes the ARM translator and its translated code, so
  it says little about a real arm64 phone.

## Recommendation

Use **way A** (extracted libraries, `System.load` of
`nativeLibraryDir/libnode.so`) for the first X-apps:

- it worked on every tested version, with no hidden APIs and no special
  install rules;
- it is the only way, with B, where updating the runtime does not kill
  running apps; each app picks up the new runtime on its next start;
- the runtime APK is a third the size to download from outside a store.

Way B is the same with a smaller install and a larger download; it is the
better choice if disk space matters more than download size. Way C adds
nothing except the forced restart on update. Way D has the strongest checks
(the system refuses to install the app without the exact runtime version and
signer) but ties every app to one exact runtime version: a runtime update
does nothing until each app ships a release built against it, and all those
versions stay installed side by side. It also needs native libraries for
every ABI the phone runs, and may not be accepted on Google Play.

## Open questions

- Nothing here ran on a real arm64 phone, with 16 KB pages, or below API 30.
- Play's acceptance of the runtime package and of apps that need it is our
  reading of the policy, not a review result.
- Whether a runtime update should restart running apps is a product choice;
  both are possible.

## Running the test

The workflow does everything: it takes `libnode.so` from the Build
workflow's cache or newest successful run (it never builds Node.js), builds
the runtime APKs and the test apps, and runs
[`run-tests.sh`](../test/shared-runtime/run-tests.sh) on each emulator image.
Each image's results are in the run summary and in the artifact
`shared-runtime-results-api-<N>`.
