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

# Installs a copy of `watch_simulator_app` on simulator `$1` as "Markneat", under `demo_bundle_id` (scripts/lib/demo.sh,
# sourced too), replacing the last one, as `install_ios_demo_app` does, for the same reasons: no URL scheme, App Group,
# App Intents, or extensions. It runs as a watch-only app, since a companion's identifier must prefix its own, and
# watchOS refuses `WKWatchOnly` beside `WKRunsIndependentlyOfCompanionApp`.
install_watch_demo_app() {
  local udid=$1 copy="$repo_root/.build/demo/watch/$watch_scheme.app"
  rm -rf "$copy"
  mkdir -p "$(dirname "$copy")" "$logs_dir"
  ditto "$watch_simulator_app" "$copy"
  rm -rf "$copy/PlugIns" "$copy/Metadata.appintents"
  /usr/libexec/PlistBuddy \
    -c "Set :CFBundleIdentifier $demo_bundle_id" \
    -c "Set :CFBundleDisplayName Markneat" \
    -c "Delete :CFBundleURLTypes" \
    -c "Delete :MarkneatURLScheme" \
    -c "Delete :MarkneatAppGroup" \
    -c "Delete :WKCompanionAppBundleIdentifier" \
    -c "Delete :WKRunsIndependentlyOfCompanionApp" \
    -c "Add :WKWatchOnly bool true" \
    "$copy/Info.plist"
  if ! codesign --force --sign - "$copy" 2>"$logs_dir/watch-demo-codesign.log"; then
    cat "$logs_dir/watch-demo-codesign.log" >&2
    return 1
  fi
  xcrun simctl uninstall "$udid" "$demo_bundle_id" >/dev/null 2>&1 || true
  xcrun simctl install "$udid" "$copy"
}
