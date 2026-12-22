#!/usr/bin/env bash
# Build libnode.so for Android arm64-v8a and collect it with its headers and
# Node's LICENSE in out_android/.
#
# Usage: tools/android_build.sh <ndk_path> <min_sdk_version>
#
# Run from anywhere inside a tree made by scripts/prepare.sh, on a Linux host.
# Set NODE_ANDROID_CCACHE=1 to compile through ccache.
set -euo pipefail

if [ $# -ne 2 ]; then
  echo "Usage: tools/android_build.sh <ndk_path> <min_sdk_version>" >&2
  exit 1
fi

NDK=$(cd "$1" && pwd)
SDK_VERSION=$2
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "${ROOT}"

# 16 KB page alignment: Android 15 and later devices may use 16 KB memory
# pages, and Google Play requires native libraries to load on them.
export LDFLAGS="${LDFLAGS:-} -Wl,-z,max-page-size=16384"

./android-configure "${NDK}" "${SDK_VERSION}" arm64
make -j "$(getconf _NPROCESSORS_ONLN)"

LIB=""
for candidate in out/Release/lib.target/libnode.so out/Release/obj.target/libnode.so; do
  if [ -f "${candidate}" ]; then LIB=${candidate}; break; fi
done
[ -n "${LIB}" ] || { echo "error: libnode.so not found after the build" >&2; exit 1; }

rm -rf out_android
mkdir -p out_android/lib/arm64-v8a
cp "${LIB}" out_android/lib/arm64-v8a/libnode.so
"${ROOT}/tools/copy_libnode_headers.sh" out_android/include/node
cp LICENSE out_android/LICENSE
echo "Built $(du -h out_android/lib/arm64-v8a/libnode.so | cut -f1) out_android/lib/arm64-v8a/libnode.so"
