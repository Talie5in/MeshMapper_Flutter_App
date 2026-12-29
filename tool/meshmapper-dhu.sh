#!/usr/bin/env bash
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
if [[ -f "$root/../.mesh-build/env.sh" ]]; then
  source "$root/../.mesh-build/env.sh"
fi
sdk=${ANDROID_HOME:?Set ANDROID_HOME to the Android SDK directory}
adb="$sdk/platform-tools/adb"
dhu="$sdk/extras/google/auto/desktop-head-unit"
if ! "$adb" get-state >/dev/null; then
  echo "Connect one USB debugging phone and authorize it. Start the Android Auto head unit server." >&2
  exit 1
fi
if [[ ${1:-} == --install ]]; then
  apk="$root/build/app/outputs/flutter-apk/app-debug.apk"
  aapt=$(find "$sdk/build-tools" -name aapt -type f | sort -V | tail -1)
  if [[ -z "$aapt" ]] || ! "$aapt" dump badging "$apk" | grep -F "package: name='net.meshmapper.aa'" >/dev/null; then
    echo "Build with AA_CLIENT=true and AA_STANDALONE=true before using --install." >&2
    exit 1
  fi
  "$adb" install -r --user 0 "$apk"
  shift
fi
if [[ ${1:-} == --cluster ]]; then
  shift
  set -- -c "$root/tool/dhu-cluster.ini" "$@"
fi
"$adb" forward tcp:5277 tcp:5277
llvm="$sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/lib"
LD_LIBRARY_PATH="$(dirname "$dhu"):$llvm:${LD_LIBRARY_PATH:-}" exec "$dhu" --adb=127.0.0.1:5277 "$@"
