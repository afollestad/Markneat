#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
source "$repo_root/scripts/lib/demo.sh"

usage() {
  cat <<USAGE
Usage: ./scripts/desktop/run.sh [-b|--build] [--demo [scene] | --device n]

Launches the debug app, building first with -b or when it's missing.

--device opens another copy of the debug app as device n (2 or more): another Mac, for trying iCloud sync on this
one, with its own workspaces, settings, and sync state (DEVELOPMENT.md, iCloud).

--demo opens a copy of the debug app, "Markneat Demo", in a demo scene (${demo_scenes[*]}; ${demo_scenes[0]} by default)
over throwaway storage. It runs beside the dev build and never reads or changes its workspaces or settings.
USAGE
}

build_first=false
demo_scene=""
device=""
while [ $# -gt 0 ]; do
  case "$1" in
    -b|--build)
      build_first=true
      shift
      ;;
    --demo)
      demo_scene=${demo_scenes[0]}
      shift
      if [ $# -gt 0 ] && [ "${1#-}" = "$1" ]; then
        if ! is_demo_scene "$1"; then
          echo "error: unknown demo scene: $1 (one of: ${demo_scenes[*]})" >&2
          exit 1
        fi
        demo_scene=$1
        shift
      fi
      ;;
    --device)
      # Written as the app reads it back, so `-SyncDevice 2` and `-SyncDevice 02` are never two copies over one storage.
      if [ $# -lt 2 ] || ! [[ $2 =~ ^([2-9]|[1-9][0-9]{1,3})$ ]]; then
        echo "error: --device takes a device number from 2 to 9999" >&2
        exit 1
      fi
      device=$2
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown argument: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [ -n "$demo_scene" ] && [ -n "$device" ]; then
  echo "error: --demo and --device can't be combined" >&2
  exit 1
fi

app=$(app_path debug)
if [ "$build_first" = true ]; then
  "$repo_root/scripts/desktop/build.sh"
elif [ ! -d "$app" ]; then
  echo "$app_name.app not found, building first..."
  "$repo_root/scripts/desktop/build.sh"
fi

if [ -n "$demo_scene" ]; then
  prepare_demo_app
  launch_demo_app "$demo_scene"
  exit 0
fi

# As a running copy's command line shows it: macOS runs an app from its resolved path, so one reached through a symlink
# or typed in another case would match nothing below, and `open -n` would start a second copy over the same storage.
app=$(realpath "$app")

# Match the dev bundle's executable path rather than the process name: an installed release build runs an executable
# with the same name and must be left alone.
executable_pattern="^$(printf '%s' "$app/Contents/MacOS/$app_name" | sed 's/[][\.*^$+?(){}|]/\\&/g')"

# The copy this run replaces, and only it: device n's, or the dev build's, however it was opened (any copy but a device's).
copy_pids() {
  local pid arguments
  for pid in $(pgrep -f "$executable_pattern" || true); do
    arguments=$(ps -ww -o args= -p "$pid" 2>/dev/null || true)
    if [ -n "$device" ]; then
      case "$arguments" in
        *" -SyncDevice $device") echo "$pid" ;;
      esac
    else
      case "$arguments" in
        *" -SyncDevice "*) ;;
        *) echo "$pid" ;;
      esac
    fi
  done
}

pids=$(copy_pids)
if [ -n "$pids" ]; then
  # Unquoted: one PID per word.
  kill $pids 2>/dev/null || true
  attempt=0
  while [ -n "$(copy_pids)" ] && [ "$attempt" -lt 50 ]; do
    sleep 0.1
    attempt=$((attempt + 1))
  done
  pids=$(copy_pids)
  if [ -n "$pids" ]; then
    kill -9 $pids 2>/dev/null || true
  fi
fi

# A new copy each time: without `-n`, `open` brings forward whichever copy of the bundle runs, a device's included.
if [ -n "$device" ]; then
  open -n "$app" --args -SyncDevice "$device"
else
  open -n "$app"
fi
