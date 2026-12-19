#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
source "$repo_root/scripts/lib/simulator_tests.sh"

tests_name=ios
run_simulator_snapshots "$repo_root/scripts/ios/test.sh" "$@"
