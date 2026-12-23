#!/usr/bin/env bash
# Check the real runtime package (runtime/build-apk.sh) on the connected
# emulator with the shared runtime test app: the app reports it missing,
# then, once installed, accepts its signer, version and Node.js, loads
# libnode.so from inside its APK and passes the smoke script.
#
# Usage: test/shared-runtime/check-runtime-apk.sh <runtime.apk> <app_dir> <results_dir> <node_version>
#   app_dir: app-one.apk and app-one-test.apk, the test app built with
#            -PruntimeCertSha256 and -PminRuntimeVersionCode of this runtime
set -uo pipefail

RUNTIME_APK=$1
APPS=$2
RES=$3
NODE_VERSION=$4
RT=com.xtechlaboratories.noderuntime
APP=nodeandroid.sharedtest
RUNNER=androidx.test.runner.AndroidJUnitRunner
CLASS=nodeandroid.sharedtest.SharedRuntimeTest
mkdir -p "${RES}"
FAILED=0

adb wait-for-device
echo "device: API $(adb shell getprop ro.build.version.sdk | tr -d '\r'), ABIs $(adb shell getprop ro.product.cpu.abilist | tr -d '\r')"

install_apk() { adb install -r "$@" 2>&1 | tr -d '\r' | tail -n1; }

# step <label> <instrument args...>: one test method in its own process.
step() {
  local label=$1
  shift
  adb logcat -c
  adb shell am instrument -w -e nodeVersion "${NODE_VERSION}" "$@" "${APP}.test/${RUNNER}" \
    > "${RES}/${label}.txt" 2>&1
  adb logcat -d -s SharedRuntime:I NodeAndroidSmoke:I >> "${RES}/${label}.txt" 2>&1
  if tr -d '\r' < "${RES}/${label}.txt" | grep -q '^OK (1 test)'; then
    echo "PASS ${label}: $(grep -o 'RESULT .*' "${RES}/${label}.txt" | tail -n1)"
  else
    echo "::error::${label} failed"
    cat "${RES}/${label}.txt"
    FAILED=1
  fi
}

adb uninstall "${RT}" > /dev/null 2>&1 || true
echo "install app: $(install_apk -g "${APPS}/app-one.apk")"
echo "install test: $(install_apk "${APPS}/app-one-test.apk")"

step missing -e class "${CLASS}#state" -e expect NOT_INSTALLED
out=$(install_apk "${RUNTIME_APK}")
echo "install runtime: ${out}"
case "${out}" in Success*) ;; *) echo "::error::the runtime did not install"; exit 1 ;; esac
adb shell dumpsys package "${RT}" | tr -d '\r' \
  | grep -E 'versionCode|versionName|flags=|pkgFlags' | head -n 6 | tee "${RES}/package.txt"
step accepted -e class "${CLASS}#state" -e expect OK
step smoke -e class "${CLASS}#smoke" -e way inapk

exit "${FAILED}"
