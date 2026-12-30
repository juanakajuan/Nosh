#!/bin/sh
# tools/build.sh [simulator id]   Generates the project and builds the app into build/.
cd "$(dirname "$0")/.." && xcodegen -q && xcodebuild -project Nosh.xcodeproj -scheme Nosh \
  -destination "$( [ -n "$1" ] && echo "id=$1" || echo "generic/platform=iOS Simulator" )" -derivedDataPath build build 2>&1 | grep -E "^/.*(error|warning):|BUILD" | sort -u
