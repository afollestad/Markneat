#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
source "$repo_root/scripts/lib/ios.sh"

if ! command -v brew >/dev/null 2>&1; then
  echo "error: Homebrew is required. Install it from https://brew.sh/ and rerun this script." >&2
  exit 1
fi

for formula in xcsift swiftlint xcodegen; do
  if brew list --formula "$formula" >/dev/null 2>&1; then
    echo "$formula already installed"
  else
    brew install "$formula"
  fi
done

echo "Resolving Swift packages..."
swift package resolve

echo "Generating the iOS app's Xcode project..."
generate_ios_project

if [ "${CI:-false}" = true ]; then
  echo "Skipping Git hook installation in CI."
elif ! git -C "$repo_root" rev-parse --git-dir >/dev/null 2>&1; then
  echo "warning: not a Git repository; skipping hook installation." >&2
elif ! "$repo_root/scripts/install-git-hooks.sh"; then
  echo "warning: Git hook installation failed; continuing setup." >&2
fi

green=$(printf '\033[32m')
reset=$(printf '\033[0m')
echo "Setup complete. Next steps:"
echo "  Build with ${green}./scripts/desktop/build.sh${reset}, run with ${green}./scripts/desktop/run.sh -b${reset}, test with ${green}./scripts/desktop/test.sh${reset},"
echo "  lint with ${green}./scripts/lint.sh${reset}, and verify snapshots with ${green}./scripts/desktop/snapshots.sh verify${reset}."
echo "  For iOS, the same commands are in ${green}./scripts/ios/${reset}; ${green}iOS/MarkneatMobile.xcodeproj${reset} opens in Xcode."
