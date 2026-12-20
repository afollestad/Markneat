#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
source "$repo_root/scripts/lib/ios.sh"
source "$repo_root/scripts/lib/watch.sh"
source "$repo_root/scripts/lib/demo.sh"

usage() {
  cat <<USAGE >&2
Usage: ./scripts/watch/run.sh [--no-xcsift] [--demo [scene]] [watch|ultra | --device [name or UDID]]

Builds the debug watch app and launches it on a simulator (watch by default), or with --device on a paired Apple Watch:
the one named, else the only one paired.

--demo opens a copy of it on the simulator, "Markneat", in a demo scene (${watch_demo_scenes[*]};
${watch_demo_scenes[0]} by default) over throwaway storage; the dev build and its data are left as they were.
USAGE
}

target=watch
device_name=
demo_scene=
while [ $# -gt 0 ]; do
  case "$1" in
    --no-xcsift)
      use_xcsift=false
      ;;
    --device)
      target=device
      ;;
    --demo)
      demo_scene=${watch_demo_scenes[0]}
      if [ $# -gt 1 ] && is_demo_scene "$2" "${watch_demo_scenes[@]}"; then
        demo_scene=$2
        shift
      fi
      ;;
    watch|ultra)
      target=$1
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
      device_name=$1
      ;;
  esac
  shift
done
if [ -n "$demo_scene" ] && [ "$target" = device ]; then
  echo "error: --demo and --device can't be combined" >&2
  exit 1
fi
xcsift_flags+=(-q)

bundle_id() {
  /usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$1/Info.plist"
}

generate_ios_project
build=(xcodebuild build -project "$ios_project" -scheme "$watch_scheme" -configuration Debug
  -derivedDataPath "$ios_derived_data" "${ios_build_settings[@]}")

if [ "$target" = device ]; then
  devices=$(mktemp -t markneat-devices)
  trap 'rm -f "$devices"' EXIT
  xcrun devicectl list devices --json-output "$devices" >/dev/null
  udid=$(python3 -I -c '
import json, sys
watches = [
    (d["deviceProperties"]["name"], d["hardwareProperties"]["udid"])
    for d in json.load(open(sys.argv[1]))["result"]["devices"]
    if d["hardwareProperties"].get("platform") == "watchOS"
    and d["hardwareProperties"].get("reality") != "simulated"
    and d["connectionProperties"].get("pairingState") == "paired"
]
matches = [udid for name, udid in watches if not sys.argv[2] or sys.argv[2] in (name, udid)]
if len(matches) == 1:
    print(matches[0])
elif not watches:
    sys.exit("error: no Apple Watch is paired; pair one in Device Hub ▸ File ▸ Pair Nearby Device")
else:
    # A watch name can hold characters nobody types, such as a no-break space.
    listed = ", ".join(f"{name} ({udid})" for name, udid in watches)
    sys.exit(f"error: name one of the paired watches, or give its UDID: {listed}")
' "$devices" "$device_name")
  # Unlike an iPhone, a watch isn't registered with the team on its own; the build registers it.
  run_filtered watch-run-build "${build[@]}" -destination "id=$udid" -allowProvisioningUpdates -allowProvisioningDeviceRegistration
  app="$ios_derived_data/Build/Products/Debug-watchos/$watch_scheme.app"
  xcrun devicectl device install app --device "$udid" "$app" >/dev/null
  xcrun devicectl device process launch --device "$udid" --terminate-existing "$(bundle_id "$app")" >/dev/null
  echo "Launched $watch_scheme on the watch."
  exit 0
fi

udid=$(watch_simulator "$target")
run_filtered watch-run-build "${build[@]}" -destination "id=$udid"
xcrun simctl boot "$udid" 2>/dev/null || true
open -b com.apple.dt.Devices
if [ -n "$demo_scene" ]; then
  install_watch_demo_app "$udid"
  xcrun simctl launch --terminate-running-process "$udid" "$demo_bundle_id" -DemoScene "$demo_scene" >/dev/null
  echo "Launched the $demo_scene demo on $(watch_device_type "$target")."
  exit 0
fi
xcrun simctl install "$udid" "$watch_simulator_app"
xcrun simctl launch --terminate-running-process "$udid" "$(bundle_id "$watch_simulator_app")" >/dev/null
echo "Launched $watch_scheme on $(watch_device_type "$target")."
