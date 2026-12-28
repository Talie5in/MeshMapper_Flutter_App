#!/usr/bin/env bash
# Run after dependency resolution and code generation. Does not install APKs.
set -euo pipefail
cd "$(dirname "$0")/../.."
sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:?Set ANDROID_HOME or ANDROID_SDK_ROOT}}
aapt=$(find "$sdk/build-tools" -type f -name aapt | sort -V | tail -1)
apk=build/app/outputs/flutter-apk/app-debug.apk
unset ORG_GRADLE_PROJECT_meshDashboard

check_build() {
  local package=$1 label=$2 category=$3
  shift 3
  flutter build apk --debug --no-pub "$@"
  local info manifest
  info=$("$aapt" dump badging "$apk")
  manifest=$("$aapt" dump xmltree "$apk" AndroidManifest.xml)
  grep -Fq "package: name='$package'" <<<"$info"
  grep -Fxq "application-label:'$label'" <<<"$info"
  grep -Fq '"meshmapper-auth"' <<<"$manifest"
  grep -Fq '"callback"' <<<"$manifest"
  if [[ $category == none ]]; then
    if grep -Eq 'androidx.car.app|WardriveCarService|CAR_SPEED' <<<"$manifest"; then
      echo 'Unexpected Android Auto component in phone build' >&2
      return 1
    fi
  else
    grep -Fq 'net.meshmapper.app.WardriveCarService' <<<"$manifest"
    grep -Fq "androidx.car.app.category.$category" <<<"$manifest"
  fi
  echo "Verified $package ($label), car category $category"
}

# The upstream release guard checks that personal access is off.
if (( $# == 0 )); then set -- phone integrated standalone; fi
for mode in "$@"; do
  case $mode in
    phone|integrated|standalone) ;;
    *) echo "Unknown configuration $mode" >&2; exit 2 ;;
  esac
  flags=()
  if [[ $mode != phone ]]; then flags+=(--dart-define=AA_CLIENT=true); fi
  if [[ $mode == standalone ]]; then flags+=(--dart-define=AA_STANDALONE=true); fi
  echo "Checking $mode"
  flutter test --no-pub "${flags[@]}" test/app_release_guard_test.dart \
    test/services/{app_auth_android,app_auth_apple,app_auth_store,app_grant_coordinator,car_map}_test.dart
  case $mode in
    phone) check_build net.meshmapper.app MeshMapper none ;;
    integrated) check_build net.meshmapper.app MeshMapper POI "${flags[@]}" ;;
    standalone) check_build net.meshmapper.aa "MeshMapper AA" POI "${flags[@]}" ;;
  esac
done
