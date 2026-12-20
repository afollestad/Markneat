#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
source "$repo_root/scripts/lib/ios.sh"
source "$repo_root/scripts/lib/watch.sh"

usage() {
  echo "usage: $0 [--no-xcsift]" >&2
}

for arg in "$@"; do
  case "$arg" in
    --no-xcsift)
      use_xcsift=false
      ;;
    *)
      usage
      exit 1
      ;;
  esac
done
xcsift_flags+=(-q)

generate_ios_project
run_filtered watch-build xcodebuild build -project "$ios_project" -scheme "$watch_scheme" \
  -destination 'generic/platform=watchOS Simulator' -derivedDataPath "$ios_derived_data" "${ios_build_settings[@]}"
# Older watches' `Int` has 32 bits (arm64_32), which only a device build compiles for, so code that overflows it fails here.
run_filtered watch-device-build xcodebuild build -project "$ios_project" -scheme "$watch_scheme" \
  -destination 'generic/platform=watchOS' -derivedDataPath "$ios_derived_data" "${ios_build_settings[@]}" CODE_SIGNING_ALLOWED=NO
# Any warning fails the build, as `scripts/ios/build.sh` does.
if grep -Eq '^ *warnings: [1-9]' "$logs_dir/watch-build.toon" "$logs_dir/watch-device-build.toon" 2>/dev/null; then
  echo "The build emitted warnings; fix them (see warnings[] above)." >&2
  exit 1
fi
echo "Built $watch_scheme for the watchOS Simulator and devices."
