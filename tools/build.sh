#!/bin/bash
# tools/build.sh [simulator id]   Generates the project and builds the app into build/.
set -eo pipefail
cd "$(dirname "$0")/.."
xcodegen -q

destination="generic/platform=iOS Simulator"
settings=(COMPILER_INDEX_STORE_ENABLE=NO)
if [[ -n "$1" ]]; then
  destination="id=$1"
elif [[ "${NOSH_UNIVERSAL_SIM:-0}" != 1 ]]; then
  settings+=("ARCHS=$(uname -m)")
fi

log=$(mktemp "${TMPDIR:-/tmp}/nosh-build.XXXXXX.log")
trap 'rm -f "$log"' EXIT

if xcodebuild -project Nosh.xcodeproj -scheme Nosh -destination "$destination" \
  -derivedDataPath build "${settings[@]}" build >"$log" 2>&1; then
  grep -E "^/.*warning:|BUILD SUCCEEDED" "$log" || true
else
  grep -E "(^/.*(error|warning):|error:|ld:|clang:|BUILD FAILED|xcodebuild:)" "$log" | head -60 >&2 || tail -40 "$log" >&2
  exit 1
fi
