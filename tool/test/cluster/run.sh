#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
cache=${GRADLE_USER_HOME:-$HOME/.gradle}/caches/modules-2/files-2.1
version=$(sed -n 's/.*"androidx.car.app:app:\([^"]*\)".*/\1/p' android/app/build.gradle.kts)
shopt -s nullglob
artifacts=("$cache/androidx.car.app/app/$version"/*/app-"$version".aar)
if [[ -z "$version" || ${#artifacts[@]} != 1 ]]; then
  echo "Build the Android Auto client first to cache the Car App library." >&2
  exit 1
fi
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
unzip -p "${artifacts[0]}" classes.jar > "$out/car-app.jar"
classpath="$out/car-app.jar"
for dep in "$cache/androidx.annotation/annotation-jvm"/*/*/*.jar \
           "$cache/org.jetbrains.kotlin/kotlin-stdlib"/*/*/*.jar; do
  classpath="$classpath:$dep"
done
javac -cp "$classpath" -d "$out" \
  android/app/src/aa/java/net/meshmapper/app/CarManeuver.java \
  tool/test/cluster/CarManeuverTest.java
java -ea -cp "$out/car-app.jar:$out" net.meshmapper.app.CarManeuverTest
