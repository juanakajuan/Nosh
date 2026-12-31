#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

usage() {
  cat <<'EOF'
Usage: scripts/deploy.sh <target> [options]

Targets:
  ios                Build Nosh, install it on your iPhone and open it.

Options:
  --device <udid>    iPhone to use (default: $NOSH_IOS_DEVICE, or the only paired iPhone)
  --debug            Build Debug instead of Release
  -h, --help         Show this help message
EOF
}

fail() {
  echo "Error: $1" >&2
  exit "${2:-1}"
}

need() { command -v "$1" >/dev/null || fail "$1 is missing. $2"; }

# Prints the UDID of the only paired physical iPhone.
find_iphone() {
  local list
  list=$(mktemp)
  xcrun devicectl list devices --timeout 20 --json-output "$list" >/dev/null || { rm -f "$list"; return 1; }
  python3 - "$list" <<'PY' || { rm -f "$list"; return 1; }
import json, sys
phones = []
for d in json.load(open(sys.argv[1]))["result"]["devices"]:
    hw = d.get("hardwareProperties", {})
    paired = d.get("connectionProperties", {}).get("pairingState") == "paired"
    if hw.get("reality") == "physical" and hw.get("deviceType") == "iPhone" and paired:
        phones.append((hw["udid"], d.get("deviceProperties", {}).get("name", "iPhone")))
if len(phones) == 1:
    print(phones[0][0])
    sys.exit()
if phones:
    print("Several iPhones are paired. Pass one with --device:", file=sys.stderr)
    for udid, name in phones:
        print(f"  {udid}  {name}", file=sys.stderr)
else:
    print("No paired iPhone found. Connect it with a cable, unlock it and tap Trust.", file=sys.stderr)
sys.exit(1)
PY
  rm -f "$list"
}

deploy_ios() {
  local bundle_id="app.nosh.ios" derived="build/deploy-ios"
  [[ $(uname -s) == Darwin ]] || fail "The ios target needs a Mac with Xcode."
  need xcodebuild "Install Xcode."
  need xcodegen "Run: brew install xcodegen"
  [[ -f Local.xcconfig ]] || fail "Local.xcconfig is missing. Create it with: DEVELOPMENT_TEAM = YOURTEAMID"

  echo "1/4 Finding iPhone..."
  [[ -n "$device" ]] || device=$(find_iphone) || exit 1

  # The login keychain stays locked in SSH sessions, and signing fails without it.
  if [[ -n "${SSH_CONNECTION:-}" && -t 0 ]]; then
    security unlock-keychain "$HOME/Library/Keychains/login.keychain-db"
  fi

  echo "2/4 Building Nosh ($configuration)..."
  xcodegen generate --quiet
  mkdir -p "$derived"
  local log="$derived/build.log"
  if ! xcodebuild -project Nosh.xcodeproj -scheme Nosh -configuration "$configuration" \
    -destination 'generic/platform=iOS' -derivedDataPath "$derived" -allowProvisioningUpdates build >"$log" 2>&1; then
    grep -E "error:" "$log" | sort -u | head -20 >&2 || tail -20 "$log" >&2
    fail "The build failed. Full log: $log"
  fi

  echo "3/4 Installing..."
  xcrun devicectl device install app --timeout 120 --device "$device" \
    "$derived/Build/Products/$configuration-iphoneos/Nosh.app" >/dev/null \
    || fail "Could not install. Check that the iPhone is unlocked and on the same network or cable."

  echo "4/4 Opening..."
  local launch_err
  if launch_err=$(xcrun devicectl device process launch --timeout 30 --terminate-existing --device "$device" "$bundle_id" 2>&1 >/dev/null); then
    echo "Done. Nosh is updated and open on your iPhone."
  elif [[ "$launch_err" == *"Locked"* || "$launch_err" == *"locked"* ]]; then
    echo "Done. Nosh is updated. Unlock your iPhone to open it."
  else
    printf '%s\n' "$launch_err" >&2
    fail "Nosh is updated, but failed to launch."
  fi
}

target=""
device="${NOSH_IOS_DEVICE:-}"
configuration="Release"

while (( $# > 0 )); do
  case "$1" in
    ios)
      [[ -z "$target" ]] || fail "Choose one target." 2
      target="$1"
      shift
      ;;
    --device)
      (( $# >= 2 )) || fail "Missing value for --device" 2
      device="$2"
      shift 2
      ;;
    --debug)
      configuration="Debug"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

case "$target" in
  ios) deploy_ios ;;
  *) usage >&2; exit 2 ;;
esac
