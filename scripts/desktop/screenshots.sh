#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
source "$repo_root/scripts/lib/demo.sh"

usage() {
  cat <<USAGE
Usage: ./scripts/desktop/screenshots.sh [-b|--build] [-o|--output <dir>] [scene ...]

Captures the window in each demo scene (${demo_scenes[*]}), or only those named, in light and dark, as
<dir>/<scene>-<light|dark>.png, .build/screenshots by default. Each is the window alone at 2x, with transparent rounded
corners and no shadow. -b builds the debug app first.

Each launch runs "Markneat Demo", the copy of the debug app that run.sh --demo also uses (and stops), locked: nothing
is clicked or typed, its window ignores the pointer so no hover effect shows, and keys typed while it's in front are
thrown away. It takes focus once per scene and theme so its window draws as active, with the editor holding the keyboard
but drawing no caret, and when another app takes focus before the capture, it's brought back, up to 3 times. "Allow
wallpaper tinting in windows" is turned off for the run and restored after. Set the system accent color to Multicolor,
or controls show it instead of Markneat's crimson. Needs a Retina display and Screen Recording access for the terminal.
USAGE
}

build_first=false
output_dir="$repo_root/.build/screenshots"
scenes=()
while [ $# -gt 0 ]; do
  case "$1" in
    -b|--build)
      build_first=true
      shift
      ;;
    -o|--output)
      if [ $# -lt 2 ]; then
        echo "error: $1 needs a value" >&2
        exit 1
      fi
      # common.sh moved to the repo root; a relative path means the caller's folder, which `cd` left in OLDPWD.
      case "$2" in
        /*) output_dir=$2 ;;
        *) output_dir="$OLDPWD/$2" ;;
      esac
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "error: unknown argument: $1" >&2
      usage >&2
      exit 1
      ;;
    *)
      if ! is_demo_scene "$1"; then
        echo "error: unknown demo scene: $1 (one of: ${demo_scenes[*]})" >&2
        exit 1
      fi
      scenes+=("$1")
      shift
      ;;
  esac
done
if [ ${#scenes[@]} -eq 0 ]; then
  scenes=("${demo_scenes[@]}")
fi

# Multicolor stores no accent, which leaves the app its own; any other choice replaces it on the active window's controls.
if defaults read -g AppleAccentColor >/dev/null 2>&1; then
  echo "warning: the system accent color isn't Multicolor, so controls show it instead of Markneat's crimson" >&2
fi

app=$(app_path debug)
if [ "$build_first" = true ]; then
  "$repo_root/scripts/desktop/build.sh"
elif [ ! -d "$app" ]; then
  echo "$app_name.app not found, building first..."
  "$repo_root/scripts/desktop/build.sh"
fi

work_dir="$repo_root/.build/screenshot-work"

# Without the notification, apps already running keep the old setting until they relaunch.
notify_tinting_changed() {
  osascript -l JavaScript -e 'ObjC.import("Foundation"); $.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately("AppleReduceDesktopTintingChanged", $(), $(), true)' >/dev/null
}

# Turns "Allow wallpaper tinting in windows" back on as the run found it: the key deleted when it was never set, or
# false, since only a value other than 1 is ever changed.
restore_tinting() {
  [ "$tinting_changed" = true ] || return 0
  tinting_changed=false
  if [ -z "$original_tinting" ]; then
    defaults delete -g AppleReduceDesktopTinting 2>/dev/null || true
  elif ! defaults write -g AppleReduceDesktopTinting -bool false; then
    echo "warning: couldn't restore \"Allow wallpaper tinting in windows\" (System Settings > Appearance)" >&2
    return 0
  fi
  notify_tinting_changed || true
}

cleanup() {
  restore_tinting
  stop_demo_app
  forget_demo_preferences
  rm -rf "$demo_storage" "$work_dir/frames"
}
tinting_changed=false
trap cleanup EXIT

# On by default: the sidebar then takes on the wallpaper's color, so captures differ from one Mac to the next. Turned
# off for the run, and restored as it ends.
original_tinting=$(defaults read -g AppleReduceDesktopTinting 2>/dev/null || true)
if [ "$original_tinting" != 1 ]; then
  defaults write -g AppleReduceDesktopTinting -bool true
  tinting_changed=true
  notify_tinting_changed
fi

rm -rf "$work_dir"
mkdir -p "$work_dir/frames" "$output_dir"
xcrun swiftc -O "$repo_root/scripts/lib/screenshot-window.swift" -o "$work_dir/screenshot-window"
xcrun swiftc -O "$repo_root/scripts/lib/screenshot-diff.swift" -o "$work_dir/screenshot-diff"
helper="$work_dir/screenshot-window"
differ="$work_dir/screenshot-diff"
prepare_demo_app

# The widest a live indicator may be, in pixels at 2x: a spinner (16pt) with room to spare, and far smaller than any
# change while the window settles.
spot_limit=48

# Succeeds when `$1` and `$2`, two `screenshot-diff` boxes in a row, both fall inside one spot no wider or taller than
# `spot_limit`: something animating in place, like a spinner, rather than a one-off change, which never repeats there.
is_spot() {
  local ax ay aw ah bx by bw bh
  case "$1$2" in *same*|*resized*) return 1 ;; esac
  [ -n "$1" ] && [ -n "$2" ] || return 1
  read -r ax ay aw ah <<<"$1"
  read -r bx by bw bh <<<"$2"
  local left=$((ax < bx ? ax : bx)) top=$((ay < by ? ay : by))
  local right=$((ax + aw > bx + bw ? ax + aw : bx + bw)) bottom=$((ay + ah > by + bh ? ay + ah : by + bh))
  [ $((right - left)) -le "$spot_limit" ] && [ $((bottom - top)) -le "$spot_limit" ]
}

# How many times one capture brings the copy back to the front before giving up, so a prompt that keeps focus isn't
# fought for the whole 30 seconds of every capture.
max_reactivations=3

# Prints the pid of the running copy once its window is on screen, giving up after 30 seconds.
wait_for_window() {
  local pid="" attempt
  for attempt in $(seq 1 300); do
    pid=${pid:-$(pgrep -f "$demo_executable_pattern" | head -n 1 || true)}
    if [ -n "$pid" ] && "$helper" "$pid" >/dev/null; then
      echo "$pid"
      return 0
    fi
    sleep 0.1
  done
  echo "error: the demo window never appeared" >&2
  return 1
}

# Captures process `$1`'s window to `$2` once it stops changing: two frames a second apart that match, at the same
# size, or that differ only where something animates in place (`is_spot`). The window can still grow after it first
# appears, so it is looked up again for every frame. Only frames taken while the copy is the active app count, since
# only then does its window draw as key; while another app has focus, the copy is brought back to the front, up to
# `max_reactivations` times. Prints the window's final width and height in points. Gives up after 30 seconds.
capture_settled() {
  local pid=$1 destination=$2
  local previous="$work_dir/frames/previous.png" current="$work_dir/frames/current.png"
  local attempt window previous_window="" window_id width height active difference previous_difference="" reactivations=0
  for attempt in $(seq 1 30); do
    sleep 1
    # Checked explicitly: this runs inside `$(...)`, where bash 3.2 ignores `set -e`.
    if ! window=$("$helper" "$pid"); then
      echo "error: the demo window closed or left the screen" >&2
      return 1
    fi
    read -r window_id width height active <<<"$window"
    if [ "$active" != 1 ]; then
      if [ "$reactivations" -ge "$max_reactivations" ]; then
        echo "error: another app keeps taking focus from the demo window" >&2
        return 1
      fi
      reactivations=$((reactivations + 1))
      echo "note: another app has focus; bringing the demo window back to the front" >&2
      # Without -n, this activates the running copy. Its output stays off stdout, which carries the size.
      open -a "$demo_app" >&2 || true
      previous_window=""
      continue
    fi
    if ! screencapture -x -o -l"$window_id" "$current"; then
      echo "error: screencapture failed; give the terminal Screen Recording access" >&2
      return 1
    fi
    difference=""
    if [ "$window" = "$previous_window" ]; then
      if ! difference=$("$differ" "$previous" "$current"); then
        return 1
      fi
      if [ "$difference" = same ] || is_spot "$difference" "$previous_difference"; then
        mv "$current" "$destination"
        echo "$width $height"
        return 0
      fi
    fi
    previous_difference=$difference
    mv "$current" "$previous"
    previous_window=$window
  done
  echo "error: the window never settled" >&2
  return 1
}

for scene in "${scenes[@]}"; do
  # Both themes are checked before either replaces the last good pair, so a scene's two captures always match.
  for theme in light dark; do
    stop_demo_app
    # A new copy comes to the front, so its window draws as key.
    launch_demo_app "$scene" -DemoTheme "$theme" -DemoLocked YES
    pid=$(wait_for_window)
    settled="$work_dir/frames/settled-$theme.png"
    size=$(capture_settled "$pid" "$settled")
    read -r width height <<<"$size"
    if [ "${width}x${height}" != "$demo_window_size" ]; then
      echo "error: the window is ${width}x${height} pt, not the demo's $demo_window_size; rebuild with -b, or use a larger screen" >&2
      exit 1
    fi
    pixel_width=$(sips -g pixelWidth "$settled" | awk '/pixelWidth/ {print $2}')
    if [ "$pixel_width" -ne $((width * 2)) ]; then
      echo "error: the capture is ${pixel_width}px wide for a ${width}pt window; capture on a Retina display" >&2
      exit 1
    fi
  done
  for theme in light dark; do
    destination="$output_dir/$scene-$theme.png"
    mv "$work_dir/frames/settled-$theme.png" "$destination"
    echo "Saved $destination"
  done
done
