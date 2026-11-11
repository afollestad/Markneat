#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
source "$repo_root/scripts/lib/demo.sh"

usage() {
  cat <<USAGE
Usage: ./scripts/run.sh [-b|--build] [--demo [scene]]

Launches the debug app, building first with -b or when it's missing.

--demo opens a copy of the debug app, "Markneat Demo", in a demo scene (${demo_scenes[*]}; ${demo_scenes[0]} by default)
over throwaway storage. It runs beside the dev build and never reads or changes its workspaces or settings.
USAGE
}

build_first=false
demo_scene=""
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

app=$(app_path debug)
if [ "$build_first" = true ]; then
  "$repo_root/scripts/build.sh"
elif [ ! -d "$app" ]; then
  echo "$app_name.app not found, building first..."
  "$repo_root/scripts/build.sh"
fi

if [ -n "$demo_scene" ]; then
  prepare_demo_app
  launch_demo_app "$demo_scene"
  exit 0
fi

# Match the dev bundle's executable path rather than the process name: an installed release build runs an executable
# with the same name and must be left alone.
executable_pattern="^$(printf '%s' "$app/Contents/MacOS/$app_name" | sed 's/[][\.*^$+?(){}|]/\\&/g')"
if pgrep -f "$executable_pattern" >/dev/null; then
  pkill -f "$executable_pattern"
  attempt=0
  while pgrep -f "$executable_pattern" >/dev/null && [ "$attempt" -lt 50 ]; do
    sleep 0.1
    attempt=$((attempt + 1))
  done
  if pgrep -f "$executable_pattern" >/dev/null; then
    pkill -9 -f "$executable_pattern"
  fi
fi

open "$app"
