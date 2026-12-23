#!/usr/bin/env bash
# Run every shared-runtime scenario on the connected emulator and write
# <results_dir>/summary.md, plus one log file per step.
#
# Usage: test/shared-runtime/run-tests.sh <dist_dir> <results_dir> <node_version>
#   dist_dir: the APKs made by the workflow's build job (see shared-runtime.yml)
#
# Most steps record what happened rather than fail: finding out what works on
# which Android version is the point. The script exits non-zero only when a
# step that must work (error states, the extracted way) does not.
set -uo pipefail

DIST=$1
RES=$2
NODE_VERSION=$3
RT=com.xtechlaboratories.noderuntime
SL=${RT}.staticlib
APP1=nodeandroid.sharedtest
APP2=nodeandroid.sharedtest.two
APP3=nodeandroid.sharedtest.staticlib
RUNNER=androidx.test.runner.AndroidJUnitRunner
CLASS=nodeandroid.sharedtest.SharedRuntimeTest
mkdir -p "${RES}"
SUMMARY="${RES}/summary.md"
MUST_FAIL=0

sh_() { adb shell "$@" | tr -d '\r'; }

adb wait-for-device
API=$(sh_ getprop ro.build.version.sdk)
{
  echo "## API ${API} ($(sh_ getprop ro.build.version.release), $(sh_ getprop ro.product.model))"
  echo
  echo "- ABIs: \`$(sh_ getprop ro.product.cpu.abilist)\`"
  echo "- native bridge: \`$(sh_ getprop ro.dalvik.vm.native.bridge)\`"
  echo "- page size: $(sh_ getconf PAGE_SIZE), SELinux: $(sh_ getenforce)"
  echo
  echo "| step | expected | result | detail |"
  echo "|---|---|---|---|"
} > "${SUMMARY}"

# record <step> <expected> <result> <detail> [must]
record() {
  local detail
  detail=$(printf '%s' "$4" | tr '|\n' '/ ' | cut -c1-600)
  printf '| %s | %s | %s | %s |\n' "$1" "$2" "$3" "${detail}" >> "${SUMMARY}"
  echo "== $1: expected $2, got $3 -- ${detail}"
  if [ "${5:-}" = must ] && [ "$2" != "$3" ]; then
    MUST_FAIL=1
  fi
}

finish() {
  {
    echo
    echo "SELinux denials for the test apps (untrusted_app): $(cat "${RES}"/*.log 2> /dev/null | grep 'avc: *denied' | grep -c 'untrusted_app')"
    cat "${RES}"/*.log 2> /dev/null | grep 'avc: *denied' | grep 'untrusted_app' | sed 's/.*avc:/    avc:/' | sort -u | head -n 10
  } >> "${SUMMARY}"
  cat "${SUMMARY}"
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    cat "${SUMMARY}" >> "${GITHUB_STEP_SUMMARY}"
  fi
  exit "${MUST_FAIL}"
}

case ",$(sh_ getprop ro.product.cpu.abilist)," in
  *,arm64-v8a,*) ;;
  *)
    record "arm64 apps can run here" yes no "no arm64-v8a in the ABI list, no ARM translation"
    finish
    ;;
esac

install_apk() { adb install -r "$@" 2>&1 | tr -d '\r' | grep -E 'Success|Failure|Error|failed' | tail -n1; }
uninstall() { adb uninstall "$1" > /dev/null 2>&1 || true; }

# instrument <app> <label> <instrument args...>: run one test method; true if it passed.
instrument() {
  local app=$1 label=$2
  shift 2
  local since
  adb logcat -c
  # Only this step's log lines, even where clearing the log does not take.
  since=$(adb shell "date '+%m-%d %H:%M:%S.000'" | tr -d '\r')
  adb shell am instrument -w -e nodeVersion "${NODE_VERSION}" "$@" "${app}.test/${RUNNER}" \
    > "${RES}/${label}.txt" 2>&1
  adb shell "logcat -d -T '${since}'" > "${RES}/${label}.log" 2>&1
  grep -E 'SharedRuntime|NodeAndroidSmoke' "${RES}/${label}.log" >> "${RES}/${label}.txt"
  tr -d '\r' < "${RES}/${label}.txt" | grep -q '^OK (1 test)'
}
# The last RESULT line of a step, or the first linker/SELinux complaint.
detail() {
  local d
  d=$(grep -o 'RESULT .*' "${RES}/$1.txt" | tail -n1 | sed 's/^RESULT //')
  if [ -z "${d}" ]; then
    d=$(grep -m1 -E 'INSTRUMENTATION_RESULT|shortMsg|Process crashed' "${RES}/$1.txt")
  fi
  local avc
  avc=$(grep 'avc: *denied' "${RES}/$1.log" | grep -m1 -E 'untrusted_app|nodeandroid|noderuntime' | sed 's/.*avc:/avc:/')
  printf '%s%s' "${d}" "${avc:+ / ${avc}}"
}
state() {
  local expect=$1 label=$2 r=fail
  instrument "${APP1}" "${label}" -e class "${CLASS}#state" -e expect "${expect}" && r=${expect}
  [ "${r}" = fail ] && r="not ${expect}"
  record "app reports runtime state: ${label}" "${expect}" "${r}" "$(detail "${label}")" must
}
smoke() {
  local app=$1 way=$2 label=$3 must=${4:-} r=FAIL
  instrument "${app}" "${label}" -e class "${CLASS}#smoke" -e way "${way}" && r=PASS
  record "smoke, way ${way}: ${label}" PASS "${r}" "$(detail "${label}")" "${must}"
}
launcher() {
  local pkg=$1 label=$2
  instrument "${APP1}" "${label}" -e class "${CLASS}#launcher" -e runtimePkg "${pkg}"
  record "launcher entries for ${pkg}" "none" "see detail" "$(detail "${label}")"
}
pid_of() { sh_ pidof "$1" 2> /dev/null || sh_ ps | awk -v p="$1" '$NF == p { print $2 }'; }
beat() { sh_ run-as "$1" cat files/heartbeat.json 2> /dev/null; }
beat_t() { beat "$1" | grep -o '"t":[0-9]*' | cut -d: -f2; }
# serve_start <app> <way> <label>: start Node in the app and wait for its first heartbeat.
serve_start() {
  local app=$1 way=$2 label=$3 i
  sh_ run-as "${app}" rm -f files/heartbeat.json files/stop
  [ "${app}" = "${APP1}" ] && adb logcat -c
  adb shell am instrument -w -e nodeVersion "${NODE_VERSION}" -e class "${CLASS}#serve" \
    -e way "${way}" -e holdSeconds 150 "${app}.test/${RUNNER}" > "${RES}/${label}.txt" 2>&1 &
  for i in $(seq 1 90); do
    [ -n "$(beat_t "${app}")" ] && return 0
    sleep 1
  done
  echo "no heartbeat from ${app} after 90 s (${i})"
  return 1
}
serve_stop() {
  local app=$1
  sh_ run-as "${app}" touch files/stop
  sleep 3
}
# Why the system or Node ended a serving app, from the log saved as <label>.log.
end_reason() {
  grep -m3 -E "Killing [0-9]+:${APP1}|Force stopping ${APP1}|Process ${APP1} \(pid [0-9]+\) has died|Fatal signal|SIGSEGV|SIGBUS|SIGILL|Abort message" \
    "${RES}/$1.log" | grep -vE 'start instr|finished inst' | sed 's/^.*\(ActivityManager\|libc\|DEBUG\)[^:]*: //' | tr '\n' ' '
}

# ----- install the test apps (no runtime yet) -----
for apk in app-one app-one-test app-two app-two-test; do
  echo "install ${apk}: $(install_apk -g "${DIST}/${apk}.apk")"
done

# ----- 3. runtime missing, wrong signer, too old, other Node major -----
uninstall "${RT}"
state NOT_INSTALLED missing
install_apk "${DIST}/runtime-impostor.apk"
state WRONG_SIGNER impostor
uninstall "${RT}"
install_apk "${DIST}/runtime-old.apk"
state TOO_OLD old
uninstall "${RT}"
install_apk "${DIST}/runtime-major25.apk"
state INCOMPATIBLE major25
uninstall "${RT}"

# ----- 1+2a. runtime with extracted libraries -----
record "install runtime (extracted)" Success "$(install_apk "${DIST}/runtime-extracted-10.apk")" "" must
launcher "${RT}" launcher-runtime
launcher "${APP1}" launcher-testapp
state OK ok-extracted
# The API 30 image's ARM translator (ndk_translation 0.2.2) stops with SIGILL
# on AdvSIMD instructions that Intl.NumberFormat runs, so the smoke script
# cannot pass there; it is recorded but not required. Real phones are not
# affected; see docs/shared-runtime.md.
smoke_must=must
[ "${API}" = 30 ] && smoke_must=
smoke "${APP1}" extracted extracted "${smoke_must}"
smoke "${APP1}" context context-on-extracted

# ----- memory and page sharing: two apps on the same runtime -----
if serve_start "${APP1}" extracted mem-one; then
  sleep 5
  record "app one still beating after 5 s" yes "$([ -n "$(pid_of "${APP1}")" ] && echo yes || echo no)" "$(beat "${APP1}" | grep -o '"beats":[0-9]*')"
  sh_ dumpsys meminfo "${APP1}" > "${RES}/meminfo-one-alone.txt"
  one_alone=$(beat "${APP1}" | grep -o '"libnode":.*')
  if serve_start "${APP2}" extracted mem-two; then
    sleep 5
    sh_ dumpsys meminfo "${APP1}" > "${RES}/meminfo-one-with-two.txt"
    sh_ dumpsys meminfo "${APP2}" > "${RES}/meminfo-two.txt"
    record "libnode.so memory, app one alone" "-" "-" "${one_alone}"
    record "libnode.so memory, app one with two running" "-" "-" "$(beat "${APP1}" | grep -o '"libnode":.*')"
    record "libnode.so memory, app two" "-" "-" "$(beat "${APP2}" | grep -o '"libnode":.*')"
    record "dumpsys meminfo app one alone" "-" "-" "$(grep -E 'TOTAL|\.so mmap' "${RES}/meminfo-one-alone.txt" | tr -s ' ' | head -n4)"
    record "dumpsys meminfo app one with two" "-" "-" "$(grep -E 'TOTAL|\.so mmap' "${RES}/meminfo-one-with-two.txt" | tr -s ' ' | head -n4)"
    serve_stop "${APP2}"
  else
    record "second app serves" yes no "$(tail -n5 "${RES}/mem-two.txt")"
  fi
  serve_stop "${APP1}"
  wait
  adb logcat -d > "${RES}/mem-one.log" 2>&1
  record "app one served the whole memory test" "ended rc=0" \
    "$(grep -q 'serve way=extracted ended rc=0' "${RES}/mem-one.log" && echo 'ended rc=0' || echo 'did not end cleanly')" "$(end_reason mem-one)"
else
  record "app serves" yes no "$(tail -n5 "${RES}/mem-one.txt")"
  wait
fi

# ----- 4. runtime updated while an app runs with the library loaded -----
# update_test <way> <new apk> <label>
update_test() {
  local way=$1 apk=$2 label=$3 pid1 pid2 t1 t2 b1 out outcome
  if ! serve_start "${APP1}" "${way}" "${label}-serve"; then
    record "update while running, way ${way}" "-" "no start" "$(tail -n5 "${RES}/${label}-serve.txt")"
    wait
    return
  fi
  sleep 5
  pid1=$(pid_of "${APP1}")
  t1=$(beat_t "${APP1}")
  b1=$(beat "${APP1}" | grep -o '"beats":[0-9]*' | cut -d: -f2)
  out=$(install_apk "${DIST}/${apk}")
  sleep 8
  adb logcat -d > "${RES}/${label}-serve.log" 2>&1
  pid2=$(pid_of "${APP1}")
  t2=$(beat_t "${APP1}")
  if [ -z "${pid2}" ]; then
    outcome="app process killed"
  elif [ "${pid1}" = "${pid2}" ] && [ "${t2:-0}" -gt "${t1:-0}" ]; then
    outcome="kept running"
  else
    outcome="pid ${pid1} -> ${pid2}, heartbeat ${t1} -> ${t2}"
  fi
  record "update while running, way ${way}" "-" "${outcome}" \
    "install: ${out}; beats before update ${b1}; after: $(beat "${APP1}" | grep -o '"libnode":{"paths":[^]]*]'); log: $(end_reason "${label}-serve")"
  serve_stop "${APP1}"
  wait
  tail -n 20 "${RES}/${label}-serve.txt"
  smoke "${APP1}" "${way}" "${label}-next-start"
}
update_test extracted runtime-extracted-11.apk update-extracted
uninstall "${RT}"
install_apk "${DIST}/runtime-extracted-10.apk"
update_test context runtime-extracted-11.apk update-context
uninstall "${RT}"
install_apk "${DIST}/runtime-extracted-10.apk"
update_test contextreg runtime-extracted-11.apk update-contextreg
uninstall "${RT}"

# ----- 2b. runtime with libraries stored in the APK -----
record "install runtime (in APK)" Success "$(install_apk "${DIST}/runtime-inapk-10.apk")" ""
smoke "${APP1}" inapk inapk
smoke "${APP1}" context context-on-inapk
update_test inapk runtime-inapk-11.apk update-inapk
uninstall "${RT}"

# ----- 2d. Android's shared library mechanisms -----
record "install runtime declaring <library> (dynamic)" Success "$(install_apk "${DIST}/runtime-dynlib.apk")" \
  "pm list libraries: $(sh_ pm list libraries | grep -i noderuntime || echo 'not listed')"
uninstall "${RT}"

if [ "${API}" -ge 26 ]; then
  out=$(install_apk "${DIST}/app-staticlib.apk")
  r=Success
  case "${out}" in *Failure*|*failed*) r=Failure ;; esac
  record "install app using <uses-static-library>, library missing" Failure "${r}" "${out}"
  uninstall "${APP3}"
  out=$(install_apk "${DIST}/runtime-staticlib-10.apk")
  record "install static library v10 (arm64 only)" Success "${out}" ""
  sl=runtime-staticlib
  case "${out}" in
    *multiArch*)
      sl=runtime-staticlib-emu
      record "install static library v10 with placeholder x86_64 libs" Success \
        "$(install_apk "${DIST}/${sl}-10.apk")" "emulator only: the device runs x86_64 natively"
      ;;
  esac
  record "install app using it" Success "$(install_apk -g "${DIST}/app-staticlib.apk")" ""
  install_apk "${DIST}/app-staticlib-test.apk" > /dev/null
  smoke "${APP3}" staticlib staticlib
  record "install static library v11 beside v10" Success "$(install_apk "${DIST}/${sl}-11.apk")" \
    "packages: $(sh_ pm list packages | grep -i noderuntime | tr '\n' ' ')"
  smoke "${APP3}" staticlib staticlib-after-v11
  sh_ dumpsys package "${SL}" > "${RES}/staticlib-dumpsys.txt"
  # With two versions installed, the one no app uses goes first.
  record "uninstall the static library (first try)" "-" "$(adb uninstall "${SL}" 2>&1 | tr -d '\r' | tail -n1)" ""
  record "uninstall the static library (second try, app still uses v10)" "-" "$(adb uninstall "${SL}" 2>&1 | tr -d '\r' | tail -n1)" ""
  smoke "${APP3}" staticlib staticlib-after-uninstall
  uninstall "${APP3}"
  uninstall "${SL}"
  uninstall "${SL}"
else
  record "static shared library" "-" "skipped" "needs API 26"
fi

# ----- disk use of each packaging, as root (google_apis images allow it) -----
if adb root > /dev/null 2>&1; then
  sleep 3
  adb wait-for-device
  for apk in runtime-extracted-10 runtime-inapk-10; do
    install_apk "${DIST}/${apk}.apk" > /dev/null
    dir=$(sh_ pm path "${RT}" | sed 's/^package://; s#/base.apk$##')
    record "installed size, ${apk}" "-" "-" "$(sh_ du -sk "${dir}" | cut -f1) kB in the code dir ($(sh_ du -sk "${dir}/lib" 2> /dev/null | cut -f1) kB unpacked libraries)"
    uninstall "${RT}"
  done
fi

finish
