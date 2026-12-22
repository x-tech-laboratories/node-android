#!/usr/bin/env bash
# Build the smoke app's native libraries for arm64-v8a and put them, with
# libnode.so and the NDK's libc++_shared.so, into the app's jniLibs.
#
# Usage: test/android-smoke/build-native.sh <ndk_path> <artifact_dir>
#   artifact_dir: the unpacked node-android artifact (lib/arm64-v8a/libnode.so,
#                 include/node/)
set -euo pipefail

NDK=$1
ART=$2
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
BIN="${NDK}/toolchains/llvm/prebuilt/linux-x86_64/bin"
SYSROOT_LIB="${NDK}/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/lib/aarch64-linux-android"
API=24
OUT="${HERE}/app/src/main/jniLibs/arm64-v8a"
LIBDIR="${ART}/lib/arm64-v8a"
INC="${ART}/include/node"
LDFLAGS=("-Wl,-z,max-page-size=16384")

mkdir -p "${OUT}"
cp "${LIBDIR}/libnode.so" "${OUT}/"
cp "${SYSROOT_LIB}/libc++_shared.so" "${OUT}/"

"${BIN}/aarch64-linux-android${API}-clang++" -shared -fPIC -O2 \
  "${HERE}/native/smoke_jni.cpp" -o "${OUT}/libsmoke.so" \
  -L "${LIBDIR}" -lnode "${LDFLAGS[@]}"

"${BIN}/aarch64-linux-android${API}-clang" -shared -fPIC -O2 \
  -DNODE_GYP_MODULE_NAME=smokeaddon -I "${INC}" \
  "${HERE}/native/addon.c" -o "${OUT}/libsmokeaddon.so" \
  -L "${LIBDIR}" -lnode "${LDFLAGS[@]}"

ls -l "${OUT}"
