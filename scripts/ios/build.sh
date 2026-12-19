#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
source "$repo_root/scripts/lib/ios.sh"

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
# For the simulator, which needs no signing setup, so a Mac-only API in what the app links fails here and in CI.
run_filtered ios-build xcodebuild build -project "$ios_project" -scheme "$ios_scheme" \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath "$ios_derived_data" "${ios_build_settings[@]}"
# Any warning fails the build: `test.sh` reuses what this compiled, so its own gate never sees these.
if grep -Eq '^ *warnings: [1-9]' "$logs_dir/ios-build.toon" 2>/dev/null; then
  echo "The build emitted warnings; fix them (see warnings[] above)." >&2
  exit 1
fi
echo "Built $ios_scheme for the iOS Simulator."
