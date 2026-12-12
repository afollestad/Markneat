#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"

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

# The package's libraries both apps link, built for the simulator so a Mac-only API in them fails here, not on iOS.
shared_schemes=(MarkneatKit MarkneatEditorCore MarkneatUI)
for scheme in "${shared_schemes[@]}"; do
  run_filtered "ios-build-$scheme" xcodebuild build -scheme "$scheme" \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$repo_root/.build/ios"
done
echo "Built ${shared_schemes[*]} for the iOS Simulator."
