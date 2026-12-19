# Shared setup for scripts/watch/*.sh; source it after common.sh and ios.sh, don't execute it. The watch app lives in the
# iOS project, which embeds it, and builds beside the iOS app's products.

watch_scheme=MarkneatWatch

# The simulators `run.sh` takes, by name.
watch_device_type() {
  case "$1" in
    watch) echo "Apple Watch Series 12 (46mm)" ;;
    ultra) echo "Apple Watch Ultra 4 (49mm)" ;;
    *) return 1 ;;
  esac
}

# The watchOS version a device's snapshot baselines were recorded on; re-record them after changing it.
watch_test_runtime() {
  case "$1" in
    watch) echo 27.0 ;;
    *) return 1 ;;
  esac
}

# The UDID of `Markneat <device type>` for `watch_device_type`'s name `$1`, or for tests (`watch_simulator <name> test`)
# `Markneat Test <device type>` on its `watch_test_runtime` (`markneat_simulator`).
watch_simulator() {
  local device_type test_runtime=""
  device_type=$(watch_device_type "$1") || {
    echo "error: unknown simulator \"$1\" (watch or ultra)" >&2
    return 1
  }
  if [ -n "${2:-}" ]; then
    test_runtime=$(watch_test_runtime "$1") || {
      echo "error: the $device_type has no snapshot baselines to test against" >&2
      return 1
    }
  fi
  markneat_simulator watchOS "$device_type" "$test_runtime"
}

# The debug app the scripts build for the simulator.
watch_simulator_app="$ios_derived_data/Build/Products/Debug-watchsimulator/$watch_scheme.app"
