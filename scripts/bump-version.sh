#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
source "$repo_root/scripts/lib/ios.sh"

usage="usage: $0 <X.Y.Z | --build>

Sets every app's and extension's version to X.Y.Z and raises the build number by one, or with --build raises the build
number alone. Commits nothing."

if [ $# -ne 1 ]; then
  echo "$usage" >&2
  exit 1
fi

info_plist="$repo_root/Resources/Info.plist"

# The version and build number in plist `$1`, as `X.Y.Z (N)`.
versions() {
  local version build
  version=$(plutil -extract CFBundleShortVersionString raw "$1") && build=$(plutil -extract CFBundleVersion raw "$1") &&
    echo "$version ($build)"
}

before=$(versions "$info_plist")
old_version=$(plutil -extract CFBundleShortVersionString raw "$info_plist")
version=$old_version
case "$1" in
  -h|--help)
    echo "$usage"
    exit 0
    ;;
  --build) ;;
  *)
    version=$1
    if ! [[ $version =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
      echo "$usage" >&2
      exit 1
    fi
    if [ "$version" = "$old_version" ] || [ "$(printf '%s\n' "$old_version" "$version" | sort -V | tail -n 1)" != "$version" ]; then
      echo "error: $version isn't above the current version, $old_version" >&2
      exit 1
    fi
    ;;
esac
build=$(($(plutil -extract CFBundleVersion raw "$info_plist") + 1))

# A failure below puts the old numbers back in every app, so running this again doesn't raise the build number twice.
backup=$(mktemp -t markneat-info-plist)
cp "$info_plist" "$backup"
finished=false
clean_up() {
  if [ "$finished" != true ]; then
    cp "$backup" "$info_plist"
    generate_ios_project >/dev/null 2>&1 || true
  fi
  rm -f "$backup"
}
trap clean_up EXIT

/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" -c "Set :CFBundleVersion $build" "$info_plist"
generate_ios_project

after=$(versions "$info_plist")
plists=(iOS/*/Info.plist)
for plist in "${plists[@]}"; do
  found=$(versions "$plist" 2>/dev/null) || found="no version"
  if [ "$found" != "$after" ]; then
    echo "error: $plist has $found, not $after; \`generate_ios_project\` (scripts/lib/ios.sh) must copy the versions into it" >&2
    exit 1
  fi
done
finished=true
echo "Raised $before to $after in the Mac app and ${#plists[@]} iOS and watch apps and extensions."
