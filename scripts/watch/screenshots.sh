#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
source "$repo_root/scripts/lib/ios.sh"
source "$repo_root/scripts/lib/watch.sh"
source "$repo_root/scripts/lib/demo.sh"

usage() {
  cat <<USAGE
Usage: ./scripts/watch/screenshots.sh [--no-xcsift] [--app-store] [-o|--output <dir>] [scene ...]

Builds the debug watch app, then captures each demo scene (${watch_demo_scenes[*]}), or only those named, on the tests'
Apple Watch simulator as <dir>/<scene>.png, .build/screenshots/watch by default: the screen alone, its corners
transparent, dark as every watch app is. watchOS takes no status bar override, so the clock shows this Mac's time.

Each capture launches the copy run.sh --demo installs, "Markneat", over throwaway storage, so the dev build and its data
are left as they were. A simulator the run boots, it shuts down again.

--app-store captures for App Store Connect instead: without transparency, as <dir>/watch/<scene>.png,
.build/screenshots/app-store by default.
USAGE
}

app_store=false
output_dir=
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
    *)
      if ! is_demo_scene "$1" "${watch_demo_scenes[@]}"; then
        echo "error: unknown demo scene: $1 (one of: ${watch_demo_scenes[*]})" >&2
        exit 1
      fi
      scenes+=("$1")
      shift
      ;;
  esac
done
if [ ${#scenes[@]} -eq 0 ]; then
  scenes=("${watch_demo_scenes[@]}")
fi
mask=alpha
if $app_store; then
  mask=ignored
  output_dir="${output_dir:-$repo_root/.build/screenshots/app-store}/watch"
fi
: "${output_dir:=$repo_root/.build/screenshots/watch}"
xcsift_flags+=(-q)

work_dir="$repo_root/.build/watch-screenshot-work"
udid=
booted=false
cleanup() {
  if [ -n "$udid" ]; then
    xcrun simctl terminate "$udid" "$demo_bundle_id" >/dev/null 2>&1 || true
    if $booted; then
      xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
    fi
  fi
  rm -rf "$work_dir"
}
trap cleanup EXIT

rm -rf "$work_dir"
mkdir -p "$work_dir" "$output_dir"
xcrun swiftc -O "$repo_root/scripts/lib/screenshot-diff.swift" -o "$work_dir/screenshot-diff"
if $app_store; then
  xcrun swiftc -O "$repo_root/scripts/lib/screenshot-flatten.swift" -o "$work_dir/screenshot-flatten"
fi

# The tests' simulator, on one watchOS version, so captures change only with the app.
udid=$(watch_simulator watch test)
generate_ios_project
run_filtered watch-screenshots-build xcodebuild build -project "$ios_project" -scheme "$watch_scheme" -configuration Debug \
  -derivedDataPath "$ios_derived_data" -destination "id=$udid" "${ios_build_settings[@]}"

if ! is_booted "$udid"; then
  xcrun simctl boot "$udid"
  booted=true
fi
xcrun simctl bootstatus "$udid" >/dev/null
install_watch_demo_app "$udid"
# The app writes it in `AppStorageProfile.demo()`'s folder, which each launch wipes, once it's in front.
shown="$(xcrun simctl get_app_container "$udid" "$demo_bundle_id" data)/tmp/MarkneatDemo/shown"
for scene in "${scenes[@]}"; do
  xcrun simctl terminate "$udid" "$demo_bundle_id" >/dev/null 2>&1 || true
  # Gone before the launch, so only this launch's marker counts.
  rm -f "$shown"
  launched=$(xcrun simctl launch "$udid" "$demo_bundle_id" -DemoScene "$scene")
  destination="$output_dir/$scene.png"
  capture_settled "$udid" "$work_dir/settled.png" "${launched##*: }" "$shown" --mask="$mask"
  if $app_store; then
    finish_app_store_capture "$work_dir/settled.png" 416x496
  fi
  mv "$work_dir/settled.png" "$destination"
  echo "Saved $destination"
done
