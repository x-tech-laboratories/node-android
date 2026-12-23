#!/usr/bin/env bash
# Build the test app's native libraries for arm64-v8a into its jniLibs: the
# smoke app's JNI glue and N-API addon, linked against libnode.so but WITHOUT
# libnode.so or libc++_shared.so in the app. Those come from the runtime
# package at run time.
#
# Usage: test/shared-runtime/build-client-native.sh <ndk_path> <artifact_dir>
set -euo pipefail

NDK=$1
ART=$2
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SMOKE="${HERE}/../android-smoke/native"
BIN="${NDK}/toolchains/llvm/prebuilt/linux-x86_64/bin"
API=24
OUT="${HERE}/client/app/src/main/jniLibs/arm64-v8a"
LIBDIR="${ART}/lib/arm64-v8a"
INC="${ART}/include/node"
LDFLAGS=("-Wl,-z,max-page-size=16384")

rm -rf "${OUT}"
mkdir -p "${OUT}"

"${BIN}/aarch64-linux-android${API}-clang++" -shared -fPIC -O2 \
  "${SMOKE}/smoke_jni.cpp" -o "${OUT}/libsmoke.so" \
  -L "${LIBDIR}" -lnode "${LDFLAGS[@]}"

"${BIN}/aarch64-linux-android${API}-clang" -shared -fPIC -O2 \
  -DNODE_GYP_MODULE_NAME=smokeaddon -I "${INC}" \
  "${SMOKE}/addon.c" -o "${OUT}/libsmokeaddon.so" \
  -L "${LIBDIR}" -lnode "${LDFLAGS[@]}"

for lib in "${OUT}"/*.so; do
  echo "$(basename "${lib}") needs: $("${BIN}/llvm-readelf" -d "${lib}" | sed -n 's/.*Shared library: \[\(.*\)\]/\1/p' | tr '\n' ' ')"
done
ls -l "${OUT}"
