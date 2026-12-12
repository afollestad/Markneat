#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
source "$repo_root/scripts/lib/ios.sh"

usage() {
  cat <<'USAGE' >&2
Usage: ./scripts/ios/run.sh [--no-xcsift] [iphone|ipad|duo | --device [name]]

Builds the debug app and launches it on a simulator (iphone by default), or with --device on a paired iPhone or iPad:
the one named, else the only one paired.
USAGE
}

target=iphone
device_name=
for arg in "$@"; do
  case "$arg" in
    --no-xcsift)
      use_xcsift=false
      ;;
    --device)
      target=device
      ;;
    iphone|ipad|duo)
      target=$arg
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      if [ "$target" != device ] || [ -n "$device_name" ]; then
        usage
        exit 1
      fi
      device_name=$arg
      ;;
  esac
done
xcsift_flags+=(-q)

bundle_id() {
  /usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$1/Info.plist"
}

generate_ios_project
build=(xcodebuild build -project "$ios_project" -scheme "$ios_scheme" -configuration Debug
  -derivedDataPath "$ios_derived_data")

if [ "$target" = device ]; then
  devices=$(mktemp -t markneat-devices)
  trap 'rm -f "$devices"' EXIT
  xcrun devicectl list devices --json-output "$devices" >/dev/null
  udid=$(python3 -I -c '
import json, sys
devices = [
    d for d in json.load(open(sys.argv[1]))["result"]["devices"]
    if d["hardwareProperties"].get("reality") == "physical"
    and d["hardwareProperties"].get("platform") == "iOS"
    and d["connectionProperties"].get("pairingState") == "paired"
]
if sys.argv[2]:
    devices = [d for d in devices if d["deviceProperties"]["name"] == sys.argv[2]]
print(devices[0]["hardwareProperties"]["udid"] if len(devices) == 1 else "")
' "$devices" "$device_name")
  if [ -z "$udid" ]; then
    echo "error: no single paired iPhone or iPad${device_name:+ named \"$device_name\"}; see xcrun devicectl list devices" >&2
    exit 1
  fi
  # Signing for a device needs the profiles Xcode makes for the team, and registers the device if it isn't yet.
  run_filtered ios-run-build "${build[@]}" -destination "id=$udid" -allowProvisioningUpdates
  app="$ios_derived_data/Build/Products/Debug-iphoneos/$ios_scheme.app"
  xcrun devicectl device install app --device "$udid" "$app" >/dev/null
  xcrun devicectl device process launch --device "$udid" --terminate-existing "$(bundle_id "$app")" >/dev/null
  echo "Launched $ios_scheme on the device."
  exit 0
fi

udid=$(ios_simulator "$target")
run_filtered ios-run-build "${build[@]}" -destination "id=$udid"
app="$ios_derived_data/Build/Products/Debug-iphonesimulator/$ios_scheme.app"
xcrun simctl boot "$udid" 2>/dev/null || true
# Xcode 27 shows simulators in DeviceHub, which replaced Simulator.app.
open -b com.apple.dt.Devices
xcrun simctl install "$udid" "$app"
xcrun simctl launch --terminate-running-process "$udid" "$(bundle_id "$app")" >/dev/null
echo "Launched $ios_scheme on $(ios_device_type "$target")."
