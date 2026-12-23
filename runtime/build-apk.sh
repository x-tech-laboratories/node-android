#!/usr/bin/env bash
# Build the X-Tech Node runtime package: an APK that holds only libnode.so,
# the NDK's libc++_shared.so (libnode.so needs it) and Node.js's licence, for
# X-Tech apps to load Node.js from. It has no code, no components and
# requests no permissions. The libraries are stored uncompressed and 16 KB
# aligned (android:extractNativeLibs="false"), so an app loads them straight
# from the APK: <sourceDir>!/lib/arm64-v8a/libnode.so.
#
# Usage: runtime/build-apk.sh <out.apk> <version_code> <version_name>
#
# Environment:
#   BUILD_TOOLS   directory with aapt2, zipalign, apksigner (build-tools 35+)
#   ANDROID_JAR   platform android.jar to link against
#   LIB_DIR       directory with libnode.so (stripped) and libc++_shared.so
#   NODE_LICENSE  Node.js's LICENSE file
#   BUILD_INFO    optional: the build's BUILD-INFO.txt, shipped as an asset
#   NODE_VERSION  e.g. v24.22.1;  NODE_MAJOR e.g. 24;  NAPI_VERSION e.g. 10
#   KEYSTORE      PKCS12 keystore to sign with
#   KEY_ALIAS     the key's alias in it
#   KS_PASS       the keystore's password, which is also the key's
set -euo pipefail

OUT=$1
VC=$2
VN=$3
PKG=com.xtechlaboratories.noderuntime

for v in BUILD_TOOLS ANDROID_JAR LIB_DIR NODE_LICENSE NODE_VERSION NODE_MAJOR NAPI_VERSION KEYSTORE KEY_ALIAS KS_PASS; do
  [ -n "${!v:-}" ] || { echo "error: ${v} is not set" >&2; exit 2; }
done
case "${VC}" in ''|*[!0-9]*) echo "error: version code ${VC} is not a number" >&2; exit 2 ;; esac

work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT

cat > "${work}/AndroidManifest.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    package="${PKG}"
    android:versionCode="${VC}"
    android:versionName="${VN}">
  <application
      android:label="X-Tech Node runtime"
      android:hasCode="false"
      android:allowBackup="false"
      android:extractNativeLibs="false">
    <meta-data android:name="nodeandroid.NODE_VERSION" android:value="${NODE_VERSION}" />
    <meta-data android:name="nodeandroid.NODE_MAJOR" android:value="${NODE_MAJOR}" />
    <meta-data android:name="nodeandroid.NAPI_VERSION" android:value="${NAPI_VERSION}" />
  </application>
</manifest>
EOF

"${BUILD_TOOLS}/aapt2" link -o "${work}/base.apk" -I "${ANDROID_JAR}" \
  --manifest "${work}/AndroidManifest.xml" \
  --min-sdk-version 24 --target-sdk-version 35

mkdir -p "${work}/stage/assets" "${work}/stage/lib/arm64-v8a"
cp "${NODE_LICENSE}" "${work}/stage/assets/LICENSE"
if [ -n "${BUILD_INFO:-}" ]; then
  cp "${BUILD_INFO}" "${work}/stage/assets/BUILD-INFO.txt"
fi
cp "${LIB_DIR}/libnode.so" "${LIB_DIR}/libc++_shared.so" "${work}/stage/lib/arm64-v8a/"
(
  cd "${work}/stage"
  zip -q -D -9 -r ../base.apk assets
  # Stored, so the dynamic linker can map them straight from the APK.
  zip -q -D -0 -r ../base.apk lib
)

# -P 16: align the stored libraries to 16 KB pages.
"${BUILD_TOOLS}/zipalign" -f -P 16 4 "${work}/base.apk" "${work}/aligned.apk"
"${BUILD_TOOLS}/zipalign" -c -P 16 4 "${work}/aligned.apk"
"${BUILD_TOOLS}/apksigner" sign --ks "${KEYSTORE}" --ks-pass env:KS_PASS \
  --ks-key-alias "${KEY_ALIAS}" --key-pass env:KS_PASS \
  --out "${OUT}" "${work}/aligned.apk"
rm -f "${OUT}.idsig"
echo "${OUT}: ${PKG} ${VN} (versionCode ${VC}), $(stat -c %s "${OUT}") bytes"
