#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"

usage() {
  echo "usage: $0 [--release] [--no-xcsift]" >&2
}

# Set CODESIGN_IDENTITY (e.g. "Developer ID Application") to sign either configuration for distribution; a release signed
# that way also needs PROVISIONING_PROFILE. Otherwise releases sign ad hoc, and debug builds sign with
# DEBUG_CODESIGN_IDENTITY (`-` for ad hoc), else an Apple Development identity, else ad hoc.
configuration=debug
# Named because the App Intents step below reads Swift Build's intermediates, and older toolchains default to another.
build_flags=(--build-system swiftbuild)
for arg in "$@"; do
  case "$arg" in
    --release)
      configuration=release
      # Releases ship for Apple silicon only, whatever Mac builds them; Markneat doesn't support Intel Macs.
      build_flags+=(--arch arm64)
      ;;
    --no-xcsift)
      use_xcsift=false
      ;;
    *)
      usage
      exit 1
      ;;
  esac
done
xcsift_flags+=(-q)

# `--product` keeps test-only targets and their dependencies out of the app build.
# The `+` guards keep macOS's bash 3.2 from treating an empty array as unbound under `set -u`.
swift_build=(swift build -c "$configuration" --product "$app_name" ${build_flags[@]+"${build_flags[@]}"})
run_filtered build "${swift_build[@]}"
bin_path=$("${swift_build[@]}" --show-bin-path)

# The app extensions the bundle carries in `Contents/PlugIns`. SwiftPM builds no bundles, so each is an executable
# product, made into `<product>.appex` below from `Resources/<product>-Info.plist` and signed with
# `Config/Extensions/<product>.entitlements`.
extensions=(MarkneatQuickLookPreview MarkneatQuickLookThumbnail MarkneatWidgetsExtension)
for extension in "${extensions[@]}"; do
  run_filtered "build-$extension" swift build -c "$configuration" --product "$extension" ${build_flags[@]+"${build_flags[@]}"}
done

app=$(app_path "$configuration")
dsyms=$(dsyms_path "$configuration")
rm -rf "$app" "$dsyms"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin_path/$app_name" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"

# Dependencies that declare SwiftPM resources build a `<package>_<target>.bundle` beside the binary, and `Bundle.module`
# looks for it in the app's resources. Test targets build theirs into the same folder whenever tests build, and those
# hold only fixtures, so they stay out, picked by target type rather than by name.
test_bundles=$(swift package describe --type json | python3 -c '
import json, sys
package = json.load(sys.stdin)
for target in package["targets"]:
    if target["type"] == "test":
        print(package["name"] + "_" + target["name"] + ".bundle")
')
find "$bin_path" -maxdepth 1 -name '*.bundle' -type d -print0 | while IFS= read -r -d '' resource_bundle; do
  bundle_name=$(basename "$resource_bundle")
  if printf '%s\n' "$test_bundles" | grep -qxF "$bundle_name"; then
    continue
  fi
  ditto "$resource_bundle" "$app/Contents/Resources/$bundle_name"
done

# SwiftPM can't compile asset catalogs or Icon Composer documents, so actool builds Assets.car and AppIcon.icns.
# Pass absolute paths: actool runs in a shared daemon that resolves relative ones against its own working directory.
partial_plist=$(mktemp -t markneat-actool)
extension_assets=$(mktemp -d -t markneat-extension-assets)
trap 'rm -rf "$partial_plist" "$extension_assets" "${entitlements_file:-}"' EXIT
if ! actool_output=$(xcrun actool "$repo_root/Resources/Assets.xcassets" "$repo_root/Resources/AppIcon.icon" \
  --compile "$app/Contents/Resources" \
  --platform macosx \
  --minimum-deployment-target 26.0 \
  --app-icon AppIcon \
  --accent-color AccentColor \
  --output-partial-info-plist "$partial_plist" \
  --output-format human-readable-text \
  --errors --warnings 2>&1); then
  echo "$actool_output" >&2
  exit 1
fi
# Show diagnostics, but not the list of compiled files.
echo "$actool_output" | awk '/^\/\* com.apple.actool.compilation-results \*\//{skip=1; next} /^\/\* /{skip=0} !skip && NF'
# actool exits 0 when `--app-icon` matches nothing, leaving the app without an icon.
if [ ! -f "$app/Contents/Resources/AppIcon.icns" ]; then
  echo "error: actool did not produce AppIcon.icns; check Resources/AppIcon.icon" >&2
  exit 1
fi
/usr/libexec/PlistBuddy -c "Merge $partial_plist" "$app/Contents/Info.plist" >/dev/null

if [ "$configuration" = debug ]; then
  # A separate identity keeps the dev build's preferences, Application Support folder, and privacy grants apart from the
  # release build's, and a scheme of its own keeps a widget's links from opening the other build.
  # Config/CodeSigning/MarkneatDebugTCC.requirements names this identifier too.
  /usr/libexec/PlistBuddy \
    -c "Set :CFBundleIdentifier com.afollestad.markneat.debug" \
    -c "Set :CFBundleDisplayName Markneat Dev" \
    -c "Set :CFBundleName Markneat Dev" \
    -c "Set :CFBundleURLTypes:0:CFBundleURLName com.afollestad.markneat.debug" \
    -c "Set :CFBundleURLTypes:0:CFBundleURLSchemes:0 markneat-dev" \
    -c "Set :MarkneatURLScheme markneat-dev" \
    "$app/Contents/Info.plist"
else
  # Ship a stripped binary; the dSYM beside the bundle symbolicates its crash reports.
  mkdir -p "$dsyms"
  ditto "$bin_path/$app_name.dSYM" "$dsyms/$app_name.app.dSYM"
  strip -rSTx "$app/Contents/MacOS/$app_name"
fi

# Each extension carries the accent color in a catalog of its own, without the app's icon: its sandbox may keep it out of
# the app's bundle, where the app's catalog is.
if ! actool_output=$(xcrun actool "$repo_root/Resources/Assets.xcassets" \
  --compile "$extension_assets" \
  --platform macosx \
  --minimum-deployment-target 26.0 \
  --output-format human-readable-text \
  --errors --warnings 2>&1); then
  echo "$actool_output" >&2
  exit 1
fi

# Each extension takes the app's versions and minimum macOS version, so its plist restates none of them, and an
# identifier under the app's own, as an embedded extension's must be: the dev build's then differs from the release's,
# so both can be installed.
plist_value() {
  /usr/libexec/PlistBuddy -c "Print :$1" "$2"
}
app_identifier=$(plist_value CFBundleIdentifier "$app/Contents/Info.plist")
for extension in "${extensions[@]}"; do
  appex="$app/Contents/PlugIns/$extension.appex"
  mkdir -p "$appex/Contents/MacOS" "$appex/Contents/Resources"
  cp "$bin_path/$extension" "$appex/Contents/MacOS/"
  cp "$extension_assets/Assets.car" "$appex/Contents/Resources/"
  cp "Resources/$extension-Info.plist" "$appex/Contents/Info.plist"
  identifier=$(plist_value CFBundleIdentifier "$appex/Contents/Info.plist")
  /usr/libexec/PlistBuddy \
    -c "Set :CFBundleIdentifier $app_identifier${identifier#com.afollestad.markneat}" \
    -c "Add :CFBundleShortVersionString string $(plist_value CFBundleShortVersionString "$app/Contents/Info.plist")" \
    -c "Add :CFBundleVersion string $(plist_value CFBundleVersion "$app/Contents/Info.plist")" \
    -c "Add :LSMinimumSystemVersion string $(plist_value LSMinimumSystemVersion "$app/Contents/Info.plist")" \
    "$appex/Contents/Info.plist"
  if [ "$configuration" = release ]; then
    ditto "$bin_path/$extension.dSYM" "$dsyms/$extension.appex.dSYM"
    strip -rSTx "$appex/Contents/MacOS/$extension"
  fi
done

# The App Intents metadata Xcode would make: SwiftPM makes none, and without it Edit Widget offers no workspaces,
# Control Center no New Note, and Siri no phrases. The intents library's comes first, then merges into the app's and the widgets', each
# bundle's from the const values its last build wrote, which its output file map names: a renamed source's stay behind.
intermediates="${bin_path%/Products/*}/Intermediates.noindex/$app_name.build/$(basename "$bin_path")"
# Each output of kind $1 that Swift Build's output file map $2 lists, one per line.
build_outputs() {
  python3 -I -c 'import json, sys
for outputs in json.load(open(sys.argv[2])).values():
    if sys.argv[1] in outputs:
        print(outputs[sys.argv[1]])' "$1" "$2"
}
intents_metadata() {
  local module=$1 build=$2 output="$extension_assets/$3" identifier=$4 binary=$5 static_list=$6
  local objects="$intermediates/$build/Objects-normal/arm64"
  mkdir -p "$output"
  build_outputs const-values "$objects/$module-OutputFileMap.json" >"$output.const"
  : >"$output.empty"
  if ! xcrun appintentsmetadataprocessor --toolchain-dir "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain" \
    --module-name "$module" --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" \
    --xcode-version "$(xcodebuild -version | awk '/Build version/ { print $3 }')" --platform-family macOS \
    --deployment-target 26.0 --target-triple arm64-apple-macos26.0 --bundle-identifier "$identifier" \
    --output "$output" --binary-file "$binary" --source-file-list "$objects/$module.SwiftFileList" \
    --metadata-file-list "$output.empty" --static-metadata-file-list "$static_list" --swift-const-vals-list "$output.const" \
    --compile-time-extraction --deployment-aware-processing --no-app-shortcuts-localization >"$logs_dir/intents-$3.log" 2>&1; then
    cat "$logs_dir/intents-$3.log" >&2
    exit 1
  fi
}
: >"$extension_assets/none.list"
# The library has no binary of its own; any of its objects stands in.
intents_objects="$intermediates/MarkneatWidgetIntents-t.build/Objects-normal/arm64"
intents_object=$(build_outputs object "$intents_objects/MarkneatWidgetIntents-OutputFileMap.json")
intents_metadata MarkneatWidgetIntents MarkneatWidgetIntents-t.build intents "" "${intents_object%%$'\n'*}" "$extension_assets/none.list"
echo "$extension_assets/intents/Metadata.appintents/extract.actionsdata" >"$extension_assets/intents.list"
widgets_appex="$app/Contents/PlugIns/MarkneatWidgetsExtension.appex"
intents_metadata "$app_name" "$app_name-p.build" app "$app_identifier" "$bin_path/$app_name" "$extension_assets/intents.list"
intents_metadata MarkneatWidgetsExtension MarkneatWidgetsExtension-p.build widgets \
  "$(plist_value CFBundleIdentifier "$widgets_appex/Contents/Info.plist")" "$bin_path/MarkneatWidgetsExtension" \
  "$extension_assets/intents.list"
ditto "$extension_assets/app/Metadata.appintents" "$app/Contents/Resources/Metadata.appintents"
ditto "$extension_assets/widgets/Metadata.appintents" "$widgets_appex/Contents/Resources/Metadata.appintents"

# iCloud sync: macOS honors the iCloud and push entitlements only when the embedded provisioning profile allows them,
# and won't launch an app that claims one its profile doesn't. So a profile is checked first
# (`scripts/lib/provisioning_profile.py`), then embedded with its entitlements, or neither goes on.
profile_tool=(python3 -I "$repo_root/scripts/lib/provisioning_profile.py")
entitlement_flags=()

# The SHA-1 of the one valid identity whose name starts with $1 ($1 itself when it's a hash), or nothing unless exactly
# one matches. Callers sign by this hash: codesign refuses a name several certificates share, an expired one included.
certificate_hash() {
  if [[ $1 =~ ^[0-9A-Fa-f]{40}$ ]]; then
    echo "$1"
    return
  fi
  local matches
  matches=$(security find-identity -v -p codesigning 2>/dev/null | awk -v name="\"$1" 'index($0, name) { print $2 }' | sort -u || true)
  if [ -n "$matches" ] && [ "$(printf '%s\n' "$matches" | wc -l | tr -d ' ')" -eq 1 ]; then
    echo "$matches"
  fi
}

# The team of the certificate whose SHA-1 is $1, from its subject's organizational unit; nothing when it isn't found.
certificate_team() {
  security find-certificate -a -Z -p 2>/dev/null |
    awk -v hash="$(echo "$1" | tr '[:lower:]' '[:upper:]')" '
      /^SHA-1 hash:/ { found = ($3 == hash) }
      found && /-----BEGIN/ { pem = 1 }
      pem { print }
      pem && /-----END/ { exit }' |
    openssl x509 -noout -subject -nameopt sep_multiline,sname 2>/dev/null |
    awk -F= '$1 ~ /OU$/ { print $2; exit }' || true
}

# Gives the app the App Group its widgets read `widgets.json` from, with `MarkneatAppGroup` naming it, when certificate
# $1 signs it; an ad hoc build gets neither (`WidgetEnvironment.snapshotURL` says why).
share_with_widgets() {
  if [ -z "${entitlements_file:-}" ]; then
    local team
    team=$(certificate_team "$1")
    if [ -z "$team" ]; then
      echo "note: no team found in the signing certificate, so this build's widgets show nothing" >&2
      return
    fi
    entitlements_file=$(mktemp -t markneat-entitlements)
    plutil -create xml1 "$entitlements_file"
    /usr/libexec/PlistBuddy -c "Add :com.apple.security.application-groups array" \
      -c "Add :com.apple.security.application-groups:0 string $team.$app_identifier" "$entitlements_file"
    entitlement_flags=(--entitlements "$entitlements_file")
  fi
  /usr/libexec/PlistBuddy -c "Add :MarkneatAppGroup string $(plist_value com.apple.security.application-groups:0 "$entitlements_file")" \
    "$app/Contents/Info.plist"
}

# Embeds profile $1 and signs the app with template $2's entitlements plus what `signed_entitlements` adds for $1.
use_profile() {
  entitlements_file=$(mktemp -t markneat-entitlements)
  "${profile_tool[@]}" entitlements "$1" "$2" "$entitlements_file"
  cp "$1" "$app/Contents/embedded.provisionprofile"
  entitlement_flags=(--entitlements "$entitlements_file")
}

# `codesign --force` with the arguments given, showing what it says only when it fails: every rebuild's "replacing
# existing signature" otherwise.
sign() {
  if ! codesign --force "$@" 2>"$logs_dir/codesign.log"; then
    cat "$logs_dir/codesign.log" >&2
    return 1
  fi
}

# The entitlements extension $1 signs with: its file's, where an empty App Group stands for the app's, which depends on
# the team signing it; the extension then names it and the app's link scheme as the app does (`WidgetEnvironment`).
extension_entitlements() {
  local file="$repo_root/Config/Extensions/$1.entitlements"
  if ! /usr/libexec/PlistBuddy -c "Print :com.apple.security.application-groups" "$file" >/dev/null 2>&1; then
    echo "$file"
    return
  fi
  local shared="$extension_assets/$1.entitlements" plist="$app/Contents/PlugIns/$1.appex/Contents/Info.plist" group
  cp "$file" "$shared"
  /usr/libexec/PlistBuddy -c "Delete :com.apple.security.application-groups" "$shared"
  /usr/libexec/PlistBuddy -c "Add :MarkneatURLScheme string $(plist_value MarkneatURLScheme "$app/Contents/Info.plist")" "$plist"
  if group=$(plist_value MarkneatAppGroup "$app/Contents/Info.plist" 2>/dev/null); then
    /usr/libexec/PlistBuddy -c "Add :com.apple.security.application-groups array" \
      -c "Add :com.apple.security.application-groups:0 string $group" "$shared"
    /usr/libexec/PlistBuddy -c "Add :MarkneatAppGroup string $group" "$plist"
  fi
  echo "$shared"
}

# Signs each extension with its entitlements and the identity and options given, which are the app's. Call it before
# signing the app, whose signature seals the extensions' as it finds them.
sign_extensions() {
  local extension entitlements
  for extension in "${extensions[@]}"; do
    # `|| return`: where a caller tests this function's result, bash doesn't stop it at a failure, and the next
    # extension's success would hide one.
    entitlements=$(extension_entitlements "$extension") || return
    sign "$@" --entitlements "$entitlements" "$app/Contents/PlugIns/$extension.appex" || return
  done
}

identity=${CODESIGN_IDENTITY:--}
if [ "$identity" != - ]; then
  # When empty, a release stops below and other builds sign by name.
  certificate=$(certificate_hash "$identity")
  if [ "$configuration" = release ]; then
    # A release without sync would ship silently, so a missing or unusable profile stops it.
    if [ -z "${PROVISIONING_PROFILE:-}" ]; then
      echo "error: set PROVISIONING_PROFILE to the Developer ID provisioning profile (DEVELOPMENT.md, iCloud)" >&2
      exit 1
    fi
    if [ -z "$certificate" ]; then
      echo "error: no single valid signing identity matches \"$identity\"" >&2
      exit 1
    fi
    "${profile_tool[@]}" check "$PROVISIONING_PROFILE" --bundle-id com.afollestad.markneat \
      --certificate "$certificate" --distribution --min-days 30 >/dev/null
    use_profile "$PROVISIONING_PROFILE" "$repo_root/Config/Entitlements/Markneat.entitlements"
  fi
  if [ -n "$certificate" ]; then
    share_with_widgets "$certificate"
  fi
  # Notarization requires the hardened runtime and a secure timestamp.
  sign_extensions --options runtime --timestamp --sign "${certificate:-$identity}"
  sign --options runtime --timestamp --sign "${certificate:-$identity}" ${entitlement_flags[@]+"${entitlement_flags[@]}"} "$app"
elif [ "$configuration" = debug ]; then
  # Privacy grants (Desktop, Documents, removable volumes) are tied to the designated requirement, and an ad hoc
  # signature's changes with every rebuild. The identifier-only requirement keeps the grants matching any signer, ad hoc
  # fallback included. The hash, not the name, picks the identity: codesign refuses a name several certificates share.
  debug_identity=${DEBUG_CODESIGN_IDENTITY:-}
  candidates=()
  if [ -n "$debug_identity" ] && [ "$debug_identity" != - ]; then
    certificate=$(certificate_hash "$debug_identity" 2>/dev/null || true)
    if [ -n "$certificate" ]; then
      candidates=("$certificate")
      debug_identity=$certificate
    else
      echo "note: no single valid signing identity matches \"$debug_identity\", so this build can't sync with iCloud" >&2
    fi
  elif [ -z "$debug_identity" ]; then
    # Every valid Apple Development identity, so the one a profile was made for signs, not merely the first listed.
    while IFS= read -r certificate; do
      candidates+=("$certificate")
    done < <(security find-identity -v -p codesigning 2>/dev/null | awk '/"Apple Development: / && !seen[$2]++ { print $2 }' || true)
    debug_identity=${candidates[0]:--}
  fi
  # Markneat Dev syncs against CloudKit's Development environment when a development profile for it lists this Mac:
  # DEBUG_PROVISIONING_PROFILE, which must be usable, or the longest-lasting usable one Xcode's profile folder holds.
  if [ ${#candidates[@]} -eq 0 ] && [ -n "${DEBUG_PROVISIONING_PROFILE:-}" ]; then
    echo "note: DEBUG_PROVISIONING_PROFILE goes unused without an Apple Development identity to sign with" >&2
  fi
  if [ ${#candidates[@]} -gt 0 ]; then
    certificate_flags=()
    for certificate in "${candidates[@]}"; do
      certificate_flags+=(--certificate "$certificate")
    done
    device=$(system_profiler SPHardwareDataType 2>/dev/null | awk -F': ' '/Provisioning UDID/ { print $2; exit }' || true)
    debug_profile=${DEBUG_PROVISIONING_PROFILE:-}
    if [ -n "$debug_profile" ]; then
      debug_identity=$("${profile_tool[@]}" check "$debug_profile" --bundle-id com.afollestad.markneat.debug \
        "${certificate_flags[@]}" --device "$device")
    elif found=$("${profile_tool[@]}" find "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles" \
      --bundle-id com.afollestad.markneat.debug "${certificate_flags[@]}" --device "$device"); then
      IFS=$'\t' read -r debug_identity debug_profile <<<"$found"
    fi
    if [ -n "$debug_profile" ]; then
      use_profile "$debug_profile" "$repo_root/Config/Entitlements/MarkneatDebug.entitlements"
    else
      echo "note: no usable Markneat Dev provisioning profile, so this build can't sync with iCloud (DEVELOPMENT.md, iCloud)" >&2
    fi
  fi
  if [ "${debug_identity:--}" != - ]; then
    share_with_widgets "$debug_identity"
  fi
  if ! sign_extensions --timestamp=none --sign "${debug_identity:--}" ||
    ! sign --timestamp=none --sign "${debug_identity:--}" ${entitlement_flags[@]+"${entitlement_flags[@]}"} \
      --requirements "$repo_root/Config/CodeSigning/MarkneatDebugTCC.requirements" "$app"; then
    # Over SSH the login keychain is usually locked, so codesign can't reach the identity's private key.
    if [ "${debug_identity:--}" != - ]; then
      echo "error: signing with $debug_identity failed; set DEBUG_CODESIGN_IDENTITY=- to sign ad hoc" >&2
    fi
    exit 1
  fi
else
  sign_extensions --sign -
  sign --sign - "$app"
fi
echo "Built $app"
