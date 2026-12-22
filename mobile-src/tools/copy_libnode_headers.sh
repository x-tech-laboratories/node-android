#!/usr/bin/env bash
# Copy the headers an embedder or a native addon compiles against into
# <dest>: Node's embedding and N-API headers, libuv and V8.
#
# Usage: tools/copy_libnode_headers.sh <dest>
set -euo pipefail

[ $# -eq 1 ] || { echo "Usage: tools/copy_libnode_headers.sh <dest>" >&2; exit 1; }
DEST=$1
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
mkdir -p "${DEST}"
DEST=$(cd "${DEST}" && pwd)
cd "${ROOT}"

cp src/js_native_api.h src/js_native_api_types.h src/node_api.h \
  src/node_api_types.h src/node_buffer.h src/node_object_wrap.h \
  src/node_version.h src/node.h "${DEST}/"

# libuv: every header under deps/uv/include, keeping the layout.
( cd deps/uv/include && find . -name '*.h' -exec cp --parents {} "${DEST}/" \; )

# V8 public headers.
cp deps/v8/include/v8*.h "${DEST}/"
for d in libplatform cppgc cppgc/internal; do
  mkdir -p "${DEST}/${d}"
  cp deps/v8/include/${d}/*.h "${DEST}/${d}/"
done
