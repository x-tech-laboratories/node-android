#!/usr/bin/env bash
# Install the smoke app and its test on a connected device or emulator, run
# the instrumentation test, and print what Node wrote.
#
# Usage: test/android-smoke/run-on-device.sh <node_version>   (e.g. v24.22.1)
set -euo pipefail

VERSION=$1
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
APK="${HERE}/app/build/outputs/apk/debug/app-debug.apk"
TEST_APK="${HERE}/app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk"
PKG=nodeandroid.smoke

adb wait-for-device
echo "device ABIs:    $(adb shell getprop ro.product.cpu.abilist)"
echo "native bridge:  $(adb shell getprop ro.dalvik.vm.native.bridge)"
echo "page size:      $(adb shell getconf PAGE_SIZE)"

adb install -r -g "${APK}"
adb install -r -g "${TEST_APK}"

# Node.js starts once per process; each am instrument call is a new process.
status=0
run_test() {
  local method=$1 log=$2 result=$3 out
  echo "===== ${method} ====="
  set +e
  out=$(adb shell am instrument -w -e nodeVersion "${VERSION}" \
    -e class "${PKG}.SmokeTest#${method}" \
    "${PKG}.test/androidx.test.runner.AndroidJUnitRunner" 2>&1)
  set -e
  echo "${out}"
  echo "----- node output -----"
  adb shell run-as "${PKG}" cat "files/${log}" || true
  echo "----- ${result} -----"
  adb shell run-as "${PKG}" cat "files/${result}" || true
  if echo "${out}" | grep -q '^OK (1 test)'; then
    echo "${method}: PASS"
  else
    echo "::error::${method} failed"
    status=1
  fi
}

run_test nodeRunsSmokeScript smoke.log smoke-result.json
run_test nodeLoadsFullIcuData icu.log icu-result.json

echo "----- logcat -----"
adb logcat -d -s NodeAndroidSmoke:I || true
# A native crash in Node leaves its backtrace here, not in Node's output.
echo "----- crashes -----"
adb logcat -d -b crash || true
adb logcat -d -s DEBUG:* libc:F || true

if [ "${status}" = 0 ]; then
  echo "Android smoke: PASS"
else
  echo "::error::Android smoke test failed"
  exit 1
fi
