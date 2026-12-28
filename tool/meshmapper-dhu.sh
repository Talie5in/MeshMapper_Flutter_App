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
  "$adb" install -r "$root/build/app/outputs/flutter-apk/app-debug.apk"
  shift
fi
"$adb" forward tcp:5277 tcp:5277
llvm="$sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/lib"
LD_LIBRARY_PATH="$llvm:${LD_LIBRARY_PATH:-}" exec "$dhu" --adb=127.0.0.1:5277 "$@"
