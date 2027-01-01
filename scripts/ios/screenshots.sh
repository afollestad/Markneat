#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
source "$repo_root/scripts/lib/ios.sh"
source "$repo_root/scripts/lib/demo.sh"

usage() {
  cat <<USAGE
Usage: ./scripts/ios/screenshots.sh [--no-xcsift] [--app-store] [-o|--output <dir>] [device ...] [scene ...]

Builds the debug app, then captures each demo scene (${demo_scenes[*]}), or only those named, on the tests' iPhone
and iPad simulators, or only those named, in light and dark, as <dir>/<scene>-<iphone|ipad>-<theme>.png,
.build/screenshots/ios by default. Each is the screen alone, its corners transparent, with the status bar showing 9:41
on January 9, and full signal and battery.

Each capture launches the copy run.sh --demo installs, "Markneat", over throwaway storage, so the dev build and its data
are left as they were. A simulator the run boots, it shuts down again, and the status bar goes back to the real one as
the run ends.

--app-store captures for App Store Connect instead: in sizes it takes, without transparency, as
<dir>/<device>/<scene>-<theme>.png, .build/screenshots/app-store by default. Its devices, all unless some are named, are
iphone, iphone-max, ipad (the 13-inch), and duo, whose two screens get a folder each, duo-outer and duo-inner.
USAGE
}

app_store_devices=(iphone iphone-max ipad duo)
app_store=false
output_dir=
devices=()
scenes=()
while [ $# -gt 0 ]; do
  case "$1" in
    --no-xcsift)
      use_xcsift=false
      shift
      ;;
    --app-store)
      app_store=true
      shift
      ;;
    -o|--output)
      if [ $# -lt 2 ]; then
        echo "error: $1 needs a value" >&2
        exit 1
      fi
      # common.sh moved to the repo root; a relative path means the caller's folder, which `cd` left in OLDPWD.
      case "$2" in
        /*) output_dir=$2 ;;
        *) output_dir="$OLDPWD/$2" ;;
      esac
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    iphone|iphone-max|ipad|duo)
      devices+=("$1")
      shift
      ;;
    *)
      if ! is_demo_scene "$1"; then
        echo "error: unknown argument: $1 (a device, ${app_store_devices[*]}, or a scene: ${demo_scenes[*]})" >&2
        exit 1
      fi
      scenes+=("$1")
      shift
      ;;
  esac
done
if $app_store; then
  : "${output_dir:=$repo_root/.build/screenshots/app-store}"
else
  : "${output_dir:=$repo_root/.build/screenshots/ios}"
  for device in ${devices[@]+"${devices[@]}"}; do
    case "$device" in
      iphone|ipad) ;;
      *)
        echo "error: $device needs --app-store" >&2
        exit 1
        ;;
    esac
  done
fi
if [ ${#devices[@]} -eq 0 ]; then
  if $app_store; then
    devices=("${app_store_devices[@]}")
  else
    devices=(iphone ipad)
  fi
fi
if [ ${#scenes[@]} -eq 0 ]; then
  scenes=("${demo_scenes[@]}")
fi
xcsift_flags+=(-q)

work_dir="$repo_root/.build/ios-screenshot-work"
# What the run changed, so the cleanup puts back only that: simulators it overrode the status bar of, and booted.
overridden=()
booted=()
cleanup() {
  local udid
  for udid in ${overridden[@]+"${overridden[@]}"}; do
    xcrun simctl status_bar "$udid" clear >/dev/null 2>&1 || true
  done
  for udid in ${booted[@]+"${booted[@]}"}; do
    xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
  done
  rm -rf "$work_dir"
}
trap cleanup EXIT

rm -rf "$work_dir"
mkdir -p "$work_dir" "$output_dir"
xcrun swiftc -O "$repo_root/scripts/lib/screenshot-diff.swift" -o "$work_dir/screenshot-diff"
if $app_store; then
  xcrun swiftc -O "$repo_root/scripts/lib/screenshot-flatten.swift" -o "$work_dir/screenshot-flatten"
fi

udids=()
for device in "${devices[@]}"; do
  # Each on one iOS version, as the tests' simulators are, so captures change only with the app.
  if $app_store; then
    udids+=("$(ios_app_store_simulator "$device")")
  else
    udids+=("$(ios_simulator "$device" test)")
  fi
done

generate_ios_project
# Every simulator runs the one build, made for the first.
run_filtered ios-screenshots-build xcodebuild build -project "$ios_project" -scheme "$ios_scheme" -configuration Debug \
  -derivedDataPath "$ios_derived_data" -destination "id=${udids[0]}" "${ios_build_settings[@]}"

# 9:41 on January 9, as Apple shows its devices. A date makes the iPad show it rather than today's; given with this Mac's
# offset on that day, it reads 9:41 in the simulator's time zone, which is this Mac's. simctl takes only ISO 8601 with
# fractional seconds, and the iPad names the wrong weekday whatever the year.
status_time=$(python3 -I -c 'import datetime; print(datetime.datetime(2024, 1, 9, 9, 41).astimezone().isoformat(timespec="milliseconds"))')

# Captures every scene on the simulator `$udid` in light and dark, as <scene>-$1-<theme>.png, or for the App Store in a
# folder `$1`, where each must be `$2` pixels; what follows goes to `simctl io screenshot`.
capture_scenes() {
  local name=$1 size=$2 scene theme launched destination mask=alpha
  shift 2
  if $app_store; then
    mask=ignored
    mkdir -p "$output_dir/$name"
  fi
  for scene in "${scenes[@]}"; do
    # Both themes are captured before either replaces the last good pair, so a scene's two captures always match.
    for theme in light dark; do
      xcrun simctl terminate "$udid" "$demo_bundle_id" >/dev/null 2>&1 || true
      # Gone before the launch, so only this launch's marker counts.
      rm -f "$shown"
      launched=$(xcrun simctl launch "$udid" "$demo_bundle_id" -DemoScene "$scene" -DemoTheme "$theme")
      capture_settled "$udid" "$work_dir/settled-$theme.png" "${launched##*: }" "$shown" --mask="$mask" "$@"
      if $app_store; then
        finish_app_store_capture "$work_dir/settled-$theme.png" "$size"
      fi
    done
    for theme in light dark; do
      if $app_store; then
        destination="$output_dir/$name/$scene-$theme.png"
      else
        destination="$output_dir/$scene-$name-$theme.png"
      fi
      mv "$work_dir/settled-$theme.png" "$destination"
      echo "Saved $destination"
    done
  done
}

for index in "${!devices[@]}"; do
  device=${devices[$index]}
  udid=${udids[$index]}
  if ! is_booted "$udid"; then
    xcrun simctl boot "$udid"
    booted+=("$udid")
  fi
  xcrun simctl bootstatus "$udid" >/dev/null
  install_ios_demo_app "$udid"
  # The app writes it in `AppStorageProfile.demo()`'s folder, which each launch wipes, once it's in front.
  shown="$(xcrun simctl get_app_container "$udid" "$demo_bundle_id" data)/tmp/MarkneatDemo/shown"
  overridden+=("$udid")
  xcrun simctl status_bar "$udid" override --time "$status_time" --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --batteryState discharging --batteryLevel 100
  # The App Store's sizes: https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/
  case "$device" in
    iphone) capture_scenes iphone 1206x2622 ;;
    iphone-max) capture_scenes iphone-max 1320x2868 ;;
    ipad) capture_scenes ipad 2064x2752 ;;
    duo)
      set_hinge "$udid" 0
      capture_scenes duo-outer 1398x2034 --display=primary
      set_hinge "$udid" 180
      capture_scenes duo-inner 2853x2007 --display=primary-1
      set_hinge "$udid" 0
      ;;
  esac
  xcrun simctl terminate "$udid" "$demo_bundle_id" >/dev/null 2>&1 || true
done
