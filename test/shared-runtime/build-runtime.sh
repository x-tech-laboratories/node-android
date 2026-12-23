#!/usr/bin/env bash
# Build one runtime APK: a package that holds only libnode.so (with the NDK's
# libc++_shared.so, which libnode.so needs) and Node's licence as an asset, and
# says in its manifest which Node.js it carries. It has no code, no
# components and requests no permissions.
#
# Usage: test/shared-runtime/build-runtime.sh <out.apk> <kind> <version_code> <keystore>
#   kind:
#     extracted  libraries compressed in the APK, unpacked on install
#                (android:extractNativeLibs="true")
#     inapk      libraries stored uncompressed and 16 KB aligned, loaded from
#                inside the APK (android:extractNativeLibs="false")
#     staticlib  like inapk, declared as a static shared library
#                (<static-library>), package <package>.staticlib
#     dynlib     no libraries, declares a dynamic shared library (<library>),
#                to see whether a third-party app may do that
#     nolib      no libraries; for the "too old", "wrong Node" and "wrong
#                signer" checks, which refuse the runtime before loading
#
# Environment:
#   BUILD_TOOLS   directory with aapt2, zipalign, apksigner (build-tools 35+)
#   ANDROID_JAR   platform android.jar to link against
#   LIB_DIR       directory with libnode.so and libc++_shared.so (arm64-v8a)
#   NODE_LICENSE  Node.js's LICENSE file
#   NODE_VERSION  e.g. v24.22.1;  NODE_MAJOR e.g. 24;  NAPI_VERSION e.g. 10
#   EXTRA_ABI_DIR optional, staticlib only: a directory whose .so files go in
#                 as lib/x86_64/. Newer Android refuses a multiArch library
#                 that lacks any ABI the device runs natively, and an x86_64
#                 emulator runs x86_64 natively. Emulator tests only.
#   KS_PASS       keystore password
#   RUNTIME_PACKAGE  package id (default com.xtechlaboratories.noderuntime)
set -euo pipefail

OUT=$1
KIND=$2
VC=$3
KS=$4
PKG=${RUNTIME_PACKAGE:-com.xtechlaboratories.noderuntime}
LIB_NAME=com.xtechlaboratories.noderuntime

extract=true
libs=yes
extra=
multiarch=false
case "${KIND}" in
  extracted) ;;
  inapk) extract=false ;;
  staticlib)
    extract=false
    PKG="${PKG}.staticlib"
    # The package manager refuses a shared library with native code otherwise.
    multiarch=true
    extra="<static-library android:name=\"${LIB_NAME}\" android:version=\"${VC}\" />"
    ;;
  dynlib)
    libs=no
    extra="<library android:name=\"${LIB_NAME}\" />"
    ;;
  nolib) libs=no ;;
  *) echo "unknown kind ${KIND}" >&2; exit 2 ;;
esac

work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT

cat > "${work}/AndroidManifest.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    package="${PKG}"
    android:versionCode="${VC}"
    android:versionName="${NODE_VERSION#v}-${VC}">
  <application
      android:label="Node.js runtime"
      android:hasCode="false"
      android:allowBackup="false"
      android:extractNativeLibs="${extract}"
      android:multiArch="${multiarch}">
    <meta-data android:name="nodeandroid.NODE_VERSION" android:value="${NODE_VERSION}" />
    <meta-data android:name="nodeandroid.NODE_MAJOR" android:value="${NODE_MAJOR}" />
    <meta-data android:name="nodeandroid.NAPI_VERSION" android:value="${NAPI_VERSION}" />
    ${extra}
  </application>
</manifest>
EOF

"${BUILD_TOOLS}/aapt2" link -o "${work}/base.apk" -I "${ANDROID_JAR}" \
  --manifest "${work}/AndroidManifest.xml" \
  --min-sdk-version 24 --target-sdk-version 35

mkdir -p "${work}/stage/assets"
cp "${NODE_LICENSE}" "${work}/stage/assets/LICENSE"
if [ "${libs}" = yes ]; then
  mkdir -p "${work}/stage/lib/arm64-v8a"
  cp "${LIB_DIR}/libnode.so" "${LIB_DIR}/libc++_shared.so" "${work}/stage/lib/arm64-v8a/"
  if [ -n "${EXTRA_ABI_DIR:-}" ]; then
    mkdir -p "${work}/stage/lib/x86_64"
    cp "${EXTRA_ABI_DIR}"/*.so "${work}/stage/lib/x86_64/"
  fi
fi
(
  cd "${work}/stage"
  zip -q -D -9 -r ../base.apk assets
  if [ "${libs}" = yes ]; then
    if [ "${extract}" = true ]; then
      zip -q -D -9 -r ../base.apk lib
    else
      # Stored, so the dynamic linker can map them straight from the APK.
      zip -q -D -0 -r ../base.apk lib
    fi
  fi
)

# -P 16: align stored .so files to 16 KB pages.
"${BUILD_TOOLS}/zipalign" -f -P 16 4 "${work}/base.apk" "${work}/aligned.apk"
"${BUILD_TOOLS}/apksigner" sign --ks "${KS}" --ks-pass env:KS_PASS \
  --out "${OUT}" "${work}/aligned.apk"
rm -f "${OUT}.idsig"
echo "${OUT}: ${PKG} versionCode ${VC} (${KIND}), $(stat -c %s "${OUT}") bytes"
