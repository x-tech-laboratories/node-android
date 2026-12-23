#!/usr/bin/env bash
# Print what a runtime APK carries, as one SHA-256 per part, so two builds can
# be compared: the libraries, Node's licence, and the decoded manifest without
# its versionCode and versionName. Signing, the version and BUILD-INFO.txt
# (which names the recipe commit) change on every run and are left out, and so
# are the SDK the manifest was linked against (platformBuildVersion*,
# compileSdkVersion*), which follows the runner's newest android.jar.
#
# Usage: runtime/payload.sh <apk>
# Environment: BUILD_TOOLS   directory with aapt2
set -euo pipefail

APK=$1
[ -n "${BUILD_TOOLS:-}" ] || { echo "error: BUILD_TOOLS is not set" >&2; exit 2; }

work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT

for f in lib/arm64-v8a/libnode.so lib/arm64-v8a/libc++_shared.so assets/LICENSE; do
  unzip -p "${APK}" "${f}" > "${work}/part"
  [ -s "${work}/part" ] || { echo "error: ${APK} has no ${f}" >&2; exit 1; }
  echo "$(sha256sum < "${work}/part" | cut -d' ' -f1)  ${f}"
done

"${BUILD_TOOLS}/aapt2" dump xmltree --file AndroidManifest.xml "${APK}" \
  | grep -vE ':(versionCode|versionName)\(|platformBuildVersion|compileSdkVersion' > "${work}/manifest"
grep -q 'nodeandroid.NODE_VERSION' "${work}/manifest" \
  || { echo "error: ${APK}'s manifest has no Node meta-data" >&2; exit 1; }
echo "$(sha256sum < "${work}/manifest" | cut -d' ' -f1)  AndroidManifest.xml (without version and build SDK)"
