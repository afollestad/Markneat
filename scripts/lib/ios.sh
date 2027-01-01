# Shared setup for scripts/ios/*.sh; source it after common.sh, don't execute it.

ios_project="$repo_root/iOS/MarkneatMobile.xcodeproj"
ios_scheme=MarkneatMobile
ios_derived_data="$repo_root/.build/ios"
# Every build leaves out the Intel simulator slice, which no Mac building Markneat needs: a run destination narrows only
# its own platform's architectures, so the watch app the iOS app embeds would otherwise build the whole package for
# Intel too, even for one simulator.
ios_build_settings=(EXCLUDED_ARCHS=x86_64)

# Generates the gitignored Xcode project from iOS/project.yml. The app reaches the package's `package` declarations by
# building under its package name, which SwiftPM derives from the checkout folder's name (lowercased, with what isn't a
# letter, digit, or underscore made `_`), so a worktree's differs: it's read here rather than written into the spec.
generate_ios_project() {
  if ! command -v xcodegen >/dev/null 2>&1; then
    echo "error: xcodegen is missing; run ./scripts/setup.sh" >&2
    return 1
  fi
  local package_name
  package_name=$(basename "$repo_root" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9_]/_/g')
  MARKNEAT_PACKAGE_NAME=$package_name xcodegen generate --quiet --spec "$repo_root/iOS/project.yml"

  # The Mac's plists hold the versions and the Markdown type's extensions for both apps, and the preview's extension
  # point and types for both previews.
  local app_plist="$repo_root/iOS/MarkneatMobile/Info.plist" preview_plist="$repo_root/iOS/MarkneatQuickLookPreview/Info.plist"
  local widgets_plist="$repo_root/iOS/MarkneatWidgetsExtension/Info.plist" watch_plist="$repo_root/iOS/MarkneatWatch/Info.plist"
  local watch_widgets_plist="$repo_root/iOS/MarkneatWatchWidgetsExtension/Info.plist"
  local versioned=("$app_plist" "$preview_plist" "$widgets_plist" "$watch_plist" "$watch_widgets_plist")
  copy_plist_key CFBundleShortVersionString "$repo_root/Resources/Info.plist" "${versioned[@]}"
  copy_plist_key CFBundleVersion "$repo_root/Resources/Info.plist" "${versioned[@]}"
  copy_plist_key UTImportedTypeDeclarations "$repo_root/Resources/Info.plist" "$app_plist"
  copy_plist_key NSExtension "$repo_root/Resources/MarkneatQuickLookPreview-Info.plist" "$preview_plist"

  # A generated project has no resolved versions of its own, so Xcode would resolve the package's unpinned transitive
  # dependencies afresh; it takes the package's instead.
  local resolved="$ios_project/project.xcworkspace/xcshareddata/swiftpm"
  mkdir -p "$resolved"
  cp "$repo_root/Package.resolved" "$resolved/Package.resolved"
}

# Copies key `$1` from plist `$2` into each plist after it, replacing what's there.
copy_plist_key() {
  local key=$1 source=$2 value plist
  shift 2
  value=$(plutil -extract "$key" xml1 -o - "$source")
  for plist in "$@"; do
    plutil -remove "$key" "$plist" >/dev/null 2>&1 || true
    plutil -insert "$key" -xml "$value" "$plist"
  done
}

# The simulators the scripts run on, by the name `run.sh` takes; tests and snapshots run on the iPhone and the iPad.
ios_device_type() {
  case "$1" in
    iphone) echo "iPhone 18 Pro" ;;
    ipad) echo "iPad Pro 11-inch (M5)" ;;
    duo) echo "iPhone Duo" ;;
    *) return 1 ;;
  esac
}

# The iOS version a device's snapshot baselines were recorded on; change one only while recording that device's again.
# The iPad's is newer because GitHub's macOS runners lose its iOS 27.0 simulator: xcodebuild can't find it once booted.
ios_test_runtime() {
  case "$1" in
    iphone) echo 27.0 ;;
    ipad) echo 27.2 ;;
    *) return 1 ;;
  esac
}

# The UDID of the simulator `Markneat <device type>` on the newest iOS runtime installed that runs it, or for tests
# (`ios_simulator <name> test`) `Markneat Test <device type>` on its `ios_test_runtime`, which `run.sh` never leaves
# rotated or at another text size.
ios_simulator() {
  local device_type test_runtime=""
  device_type=$(ios_device_type "$1") || {
    echo "error: unknown simulator \"$1\" (iphone, ipad, or duo)" >&2
    return 1
  }
  if [ -n "${2:-}" ]; then
    test_runtime=$(ios_test_runtime "$1") || {
      echo "error: the $device_type has no snapshot baselines to test against" >&2
      return 1
    }
  fi
  markneat_simulator iOS "$device_type" "$test_runtime"
}

# The UDID of the simulator App Store screenshots are taken on, by the name `screenshots.sh --app-store` takes. The iPad is
# the 13-inch, not the tests', because App Store Connect requires that size; the Duo's iOS is the first that lets
# `set_hinge` move it.
ios_app_store_simulator() {
  case "$1" in
    iphone) ios_simulator iphone test ;;
    iphone-max) markneat_simulator iOS "iPhone 18 Pro Max" 27.2 ;;
    ipad) markneat_simulator iOS "iPad Pro 13-inch (M5)" 27.2 ;;
    duo) markneat_simulator iOS "iPhone Duo" 27.3 ;;
    *) return 1 ;;
  esac
}

# The UDID of `Markneat <device type>` on the newest `$1` (iOS, watchOS) runtime installed that runs it, or with a
# runtime version `$3`, `Markneat Test <device type>` on that one. Made the first time it's asked for, so a run never
# lands on a simulator someone else set up differently.
markneat_simulator() {
  local platform=$1 device_type=$2 test_runtime=$3 runtime name udid
  runtime=$(xcrun simctl list runtimes --json | python3 -I -c '
import json, sys
runtimes = [
    r for r in json.load(sys.stdin)["runtimes"]
    if r["platform"] == sys.argv[3] and r["isAvailable"]
    and any(t["name"] == sys.argv[2] for t in r.get("supportedDeviceTypes", []))
]
if sys.argv[1]:
    runtimes = [r for r in runtimes if r["version"] == sys.argv[1]]
runtimes.sort(key=lambda r: [int(part) for part in r["version"].split(".")])
print(runtimes[-1]["identifier"] if runtimes else "")
' "$test_runtime" "$device_type" "$platform")
  if [ -z "$runtime" ] && [ -n "$test_runtime" ]; then
    echo "error: $platform $test_runtime isn't installed; install it with xcodebuild -downloadPlatform $platform -buildVersion $test_runtime" >&2
    return 1
  elif [ -z "$runtime" ]; then
    echo "error: no $platform simulator runtime installed runs the $device_type; add one in Xcode ▸ Settings ▸ Components" >&2
    return 1
  fi
  name="Markneat ${test_runtime:+Test }$device_type"
  udid=$(xcrun simctl list devices --json | python3 -I -c '
import json, sys
devices = json.load(sys.stdin)["devices"].get(sys.argv[1], [])
print(next((d["udid"] for d in devices if d["name"] == sys.argv[2] and d["isAvailable"]), ""))
' "$runtime" "$name")
  if [ -z "$udid" ]; then
    udid=$(xcrun simctl create "$name" "$device_type" "$runtime") || return 1
  fi
  echo "$udid"
}

is_booted() {
  xcrun simctl list devices --json | python3 -I -c '
import json, sys
devices = [d for runtime in json.load(sys.stdin)["devices"].values() for d in runtime]
sys.exit(0 if any(d["udid"] == sys.argv[1] and d["state"] == "Booted" for d in devices) else 1)
' "$1"
}

# Folds the booted iPhone Duo simulator `$1` to `$2` degrees: 0 is closed, 180 flat open. simctl can't, but a UI test can.
set_hinge() {
  TEST_RUNNER_HINGE_DEGREES=$2 run_filtered ios-hinge xcodebuild test -project "$ios_project" -scheme MarkneatHinge \
    -destination "id=$1" -derivedDataPath "$ios_derived_data" "${ios_build_settings[@]}" >/dev/null || {
    echo "error: couldn't fold or unfold the iPhone Duo; see $logs_dir/ios-hinge.log" >&2
    return 1
  }
}

# Captures simulator `$1`'s screen to `$2` once the app, process `$3`, is in front, which it says by writing
# `$4`, and stops changing the screen: two captures a second apart that match pixel for pixel. Gives up after 30
# seconds, or when the app has quit, so neither a crash nor the home screen ever passes for a scene. Any further arguments
# go to `simctl io screenshot`. Needs `work_dir` to hold scripts/lib/screenshot-diff.swift built as `screenshot-diff`.
capture_settled() {
  local udid=$1 destination=$2 pid=$3 shown=$4
  shift 4
  local previous="$work_dir/previous.png" current="$work_dir/current.png" attempt
  rm -f "$previous"
  for attempt in $(seq 1 30); do
    sleep 1
    if ! kill -0 "$pid" 2>/dev/null; then
      echo "error: the app quit before its capture; see the simulator's crash logs" >&2
      return 1
    fi
    if [ ! -f "$shown" ]; then
      continue
    fi
    if ! xcrun simctl io "$udid" screenshot --type=png "$@" "$current" >"$work_dir/io.log" 2>&1; then
      cat "$work_dir/io.log" >&2
      return 1
    fi
    if [ -f "$previous" ] && [ "$("$work_dir/screenshot-diff" "$previous" "$current")" = same ]; then
      mv "$current" "$destination"
      return 0
    fi
    mv "$current" "$previous"
  done
  if [ ! -f "$shown" ]; then
    echo "error: the app never came to the front" >&2
  else
    echo "error: the screen never settled" >&2
  fi
  return 1
}

# Makes capture `$1` one App Store Connect takes, without an alpha channel, and checks that it's `$2` pixels, as
# <width>x<height>. Needs `work_dir` to hold scripts/lib/screenshot-flatten.swift built as `screenshot-flatten`.
finish_app_store_capture() {
  local found
  "$work_dir/screenshot-flatten" "$1" || return 1
  found=$(sips -g pixelWidth -g pixelHeight "$1" | awk '/pixelWidth/ { width = $2 } /pixelHeight/ { print width "x" $2 }')
  if [ "$found" != "$2" ]; then
    echo "error: the capture is $found pixels; the App Store takes $2" >&2
    return 1
  fi
}

# The debug app the scripts build for the simulator.
ios_simulator_app="$ios_derived_data/Build/Products/Debug-iphonesimulator/$ios_scheme.app"

# Installs a copy of `ios_simulator_app` on simulator `$1` as "Markneat", under `demo_bundle_id` (scripts/lib/demo.sh,
# sourced too), replacing the last one with its saved windows, so a demo leaves the dev build running and its state
# alone, and an iPad's status bar names the app as people see it. The copy claims no document types, so Files never
# offers it to open a real file, which a demo would edit; no share or widget links, which would reach it without a
# scene; and names no App Group, though its binary still claims the dev build's. It carries no App Intents, which would
# list a second New Note beside the dev build's, and no extensions or watch app: theirs would no longer sit under its
# identifier, which `simctl install` refuses.
# Re-identifying breaks the signature, so it's signed again ad hoc, which a simulator accepts.
install_ios_demo_app() {
  local udid=$1 copy="$repo_root/.build/demo/ios/$ios_scheme.app"
  rm -rf "$copy"
  mkdir -p "$(dirname "$copy")" "$logs_dir"
  ditto "$ios_simulator_app" "$copy"
  rm -rf "$copy/PlugIns" "$copy/Watch" "$copy/Metadata.appintents"
  /usr/libexec/PlistBuddy \
    -c "Set :CFBundleIdentifier $demo_bundle_id" \
    -c "Set :CFBundleDisplayName Markneat" \
    -c "Delete :CFBundleDocumentTypes" \
    -c "Delete :CKSharingSupported" \
    -c "Delete :CFBundleURLTypes" \
    -c "Delete :MarkneatURLScheme" \
    -c "Delete :MarkneatAppGroup" \
    "$copy/Info.plist"
  if ! codesign --force --sign - "$copy" 2>"$logs_dir/ios-demo-codesign.log"; then
    cat "$logs_dir/ios-demo-codesign.log" >&2
    return 1
  fi
  xcrun simctl uninstall "$udid" "$demo_bundle_id" >/dev/null 2>&1 || true
  xcrun simctl install "$udid" "$copy"
}
