#!/usr/bin/env bash
# Make the smoke app's test-only assets, which are not kept in the repository:
#
#   assets/tls/key.pem, cert.pem   a self-signed certificate for localhost and
#                                  127.0.0.1, made fresh, for the TLS check
#   assets/icu/icudt<N>l.dat       the full ICU data file for the ICU version
#                                  Node.js uses, for the ICU data check
#
# The library is built with English-only ICU; the ICU data check starts Node
# with --icu-data-dir pointing at the full data, to show other languages can
# be added at start without rebuilding. The runtime package does not ship it.
#
# The data file comes from the ICU source release that Node.js names in
# tools/icu/current_ver.dep, checked against the hashes below. A Node.js
# upgrade that moves to another ICU fails here until they are updated.
#
# Usage: test/android-smoke/make-test-assets.sh <node_version>   (e.g. v24.22.1)
#        test/android-smoke/make-test-assets.sh --tls-only     (certificate only)
set -euo pipefail

NODE_TAG=$1
ICU_URL=https://github.com/unicode-org/icu/releases/download/release-78.3/icu4c-78.3-sources.tgz
ICU_SHA256=3a2e7a47604ba702f345878308e6fefeca612ee895cf4a5f222e7955fabfe0c0
ICU_DAT=icudt78l.dat
ICU_DAT_SHA256=d5cf2a40dccbe471781ec7af85693bff542ff12f0b670c9630c4e72d60714b8b

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ASSETS="${HERE}/app/src/main/assets"
work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT

mkdir -p "${ASSETS}/tls"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
  -days 30 -subj /CN=localhost \
  -addext subjectAltName=DNS:localhost,IP:127.0.0.1 \
  -keyout "${ASSETS}/tls/key.pem" -out "${ASSETS}/tls/cert.pem" 2>/dev/null
echo "made a self-signed test certificate in ${ASSETS}/tls"
[ "${NODE_TAG}" = --tls-only ] && exit 0

dep_url="https://raw.githubusercontent.com/nodejs/node/${NODE_TAG}/tools/icu/current_ver.dep"
curl -fsSL --retry 3 -o "${work}/current_ver.dep" "${dep_url}"
grep -qF "\"${ICU_URL}\"" "${work}/current_ver.dep" || {
  echo "error: Node.js ${NODE_TAG} names another ICU source than ${ICU_URL}:" >&2
  cat "${work}/current_ver.dep" >&2
  exit 1
}

curl -fsSL --retry 3 -o "${work}/icu.tgz" "${ICU_URL}"
echo "${ICU_SHA256}  ${work}/icu.tgz" | sha256sum -c -
tar -xzf "${work}/icu.tgz" -C "${work}" "icu/source/data/in/${ICU_DAT}"
echo "${ICU_DAT_SHA256}  ${work}/icu/source/data/in/${ICU_DAT}" | sha256sum -c -
mkdir -p "${ASSETS}/icu"
cp "${work}/icu/source/data/in/${ICU_DAT}" "${ASSETS}/icu/"
ls -l "${ASSETS}/icu"
