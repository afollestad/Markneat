#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
source "$repo_root/scripts/lib/ios.sh"
source "$repo_root/scripts/lib/watch.sh"
source "$repo_root/scripts/lib/simulator_tests.sh"

tests_name=watch
tests_scheme=$watch_scheme
tests_target=MarkneatWatchTests
tests_platform="watchOS Simulator"
tests_devices=(watch)
tests_simulator=watch_simulator
run_simulator_tests "$@"
