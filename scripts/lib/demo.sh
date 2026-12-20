# Demo launches for each app's run.sh --demo and screenshots.sh; source it after common.sh, don't execute it.

# The Mac's and iOS's `DemoScene`s (Sources/MarkneatAppCore/Demo/DemoSeed.swift), and the watch's, each in the order its
# screenshots.sh captures them; the first is `run.sh --demo`'s default. `DemoModeTests` checks that these match the app's.
demo_scenes=(showcase editing tables source)
watch_demo_scenes=(notes showcase)

# Every app's demo copy's bundle identifier (`DemoLaunch.bundleIdentifier`), so a demo keeps its state out of the dev
# build's, and runs beside it.
demo_bundle_id=com.afollestad.markneat.shots
# `DemoMode.windowSize`, in points. scripts/desktop/screenshots.sh checks every capture against it, so a debug build
# too old for demo mode, which opens an ordinary window, never passes for a scene.
demo_window_size=1280x800
demo_app="$repo_root/.build/demo/$app_name.app"
# `AppStorageProfile.demo()`'s folder, under the app's temporary directory, which is the per-user one even when the
# shell's TMPDIR points elsewhere. Each demo launch wipes it; its preferences live only in memory.
demo_storage="$(getconf DARWIN_USER_TEMP_DIR)MarkneatDemo"
demo_executable_pattern="^$(printf '%s' "$demo_app/Contents/MacOS/$app_name" | sed 's/[][\.*^$+?(){}|]/\\&/g')"

# Whether `$1` is one of the scenes after it, else one of `demo_scenes`.
is_demo_scene() {
  local wanted=$1 scene
  shift
  if [ $# -eq 0 ]; then
    set -- "${demo_scenes[@]}"
  fi
  for scene in "$@"; do
    if [ "$scene" = "$wanted" ]; then
      return 0
    fi
  done
  return 1
}

stop_demo_app() {
  pkill -f "$demo_executable_pattern" 2>/dev/null || true
  local attempt=0
  while pgrep -f "$demo_executable_pattern" >/dev/null && [ "$attempt" -lt 50 ]; do
    sleep 0.1
    attempt=$((attempt + 1))
  done
  pkill -9 -f "$demo_executable_pattern" 2>/dev/null || true
}

# Copies the debug app to `demo_app` as "Markneat Demo" under `demo_bundle_id`, stopping a demo already running from
# there. The copy claims no document types, so Finder never offers it to open a real file, which a demo would edit, nor
# the widgets' URL scheme and App Group, which are the dev build's, and carries no extensions or App Intents, which
# would register beside the dev build's under its identifiers.
# Re-identifying breaks the signature, so the copy is signed again ad hoc; a demo needs no privacy permissions.
prepare_demo_app() {
  stop_demo_app
  rm -rf "$demo_app"
  mkdir -p "$(dirname "$demo_app")" "$logs_dir"
  ditto "$(app_path debug)" "$demo_app"
  /usr/libexec/PlistBuddy \
    -c "Set :CFBundleIdentifier $demo_bundle_id" \
    -c "Set :CFBundleDisplayName Markneat Demo" \
    -c "Set :CFBundleName Markneat Demo" \
    -c "Delete :CFBundleDocumentTypes" \
    "$demo_app/Contents/Info.plist"
  # Each only where the build has it: an ad hoc build names no group, and one from before widgets has no scheme.
  local key
  for key in CFBundleURLTypes MarkneatURLScheme MarkneatAppGroup; do
    if /usr/libexec/PlistBuddy -c "Print :$key" "$demo_app/Contents/Info.plist" >/dev/null 2>&1; then
      /usr/libexec/PlistBuddy -c "Delete :$key" "$demo_app/Contents/Info.plist"
    fi
  done
  rm -rf "$demo_app/Contents/PlugIns" "$demo_app/Contents/Resources/Metadata.appintents"
  if ! codesign --force --sign - "$demo_app" 2>"$logs_dir/demo-codesign.log"; then
    cat "$logs_dir/demo-codesign.log" >&2
    return 1
  fi
}

# Forgets what AppKit saved in the demo copy's defaults domain (its window and split view frames); call it once
# `stop_demo_app` has run, or the demo writes them back. `defaults delete` empties the domain but leaves its file, so the
# file goes too.
forget_demo_preferences() {
  defaults delete "$demo_bundle_id" >/dev/null 2>&1 || true
  rm -f "$HOME/Library/Preferences/$demo_bundle_id.plist"
}

# Opens a new copy of `demo_app` in scene `$1`, passing any further arguments on to the app; call it once `stop_demo_app`
# has run. The window frame a previous demo saved is forgotten first, so the window opens at `DemoMode.windowSize`.
launch_demo_app() {
  local scene=$1
  shift
  forget_demo_preferences
  open -n -a "$demo_app" --args -DemoScene "$scene" -ApplePersistenceIgnoreState YES "$@"
}
