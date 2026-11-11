#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"

# Re-derives Resources/Assets.xcassets/AccentColor.colorset from the icon's crimson; run it whenever the icon changes.
# `scripts/lib/accent-from-icon.swift` documents the sampling and the contrast rules.
icon="$repo_root/Resources/AppIcon.icon"

# The foreground artwork is whichever image the Icon Composer document's layers name; sampling needs exactly one.
image_names=$(python3 -I -c '
import json, sys
with open(sys.argv[1]) as handle:
    document = json.load(handle)
names = {
    specialization["value"]
    for group in document.get("groups", [])
    for layer in group.get("layers", [])
    for specialization in layer.get("image-name-specializations", [])
}
print("\n".join(sorted(names)))
' "$icon/icon.json")
image_count=$(printf '%s\n' "$image_names" | grep -c . || true)
if [ "$image_count" -ne 1 ]; then
  echo "error: expected exactly one layer image in $icon/icon.json, found $image_count" >&2
  exit 1
fi

tool_dir="$repo_root/.build/tools"
mkdir -p "$tool_dir"
xcrun swiftc -O "$repo_root/scripts/lib/accent-from-icon.swift" -o "$tool_dir/accent-from-icon"
"$tool_dir/accent-from-icon" \
  "$icon/Assets/$image_names" \
  "$repo_root/Resources/Assets.xcassets/AccentColor.colorset/Contents.json"
