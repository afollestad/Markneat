#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
source "$repo_root/scripts/lib/ios.sh"
source "$repo_root/scripts/lib/simulator_tests.sh"

tests_name=ios
tests_scheme=$ios_scheme
tests_target=MarkneatMobileTests
tests_platform="iOS Simulator"
tests_devices=(iphone ipad)
tests_simulator=ios_simulator
run_simulator_tests "$@"
