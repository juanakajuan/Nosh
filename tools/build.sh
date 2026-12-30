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

xcodebuild -project Nosh.xcodeproj -scheme Nosh -destination "$destination" \
  -derivedDataPath build "${settings[@]}" build 2>&1 |
  grep -E "^/.*(error|warning):|BUILD|xcodebuild: error:" | sort -u
