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

set +e
OUT=$(adb shell am instrument -w -e nodeVersion "${VERSION}" \
  "${PKG}.test/androidx.test.runner.AndroidJUnitRunner" 2>&1)
set -e
echo "${OUT}"

echo "----- node output -----"
adb shell run-as "${PKG}" cat files/smoke.log || true
echo "----- smoke-result.json -----"
adb shell run-as "${PKG}" cat files/smoke-result.json || true
echo "----- logcat -----"
adb logcat -d -s NodeAndroidSmoke:I || true

if echo "${OUT}" | grep -q '^OK (1 test)'; then
  echo "Android smoke: PASS"
else
  echo "::error::Android smoke test failed"
  exit 1
fi
