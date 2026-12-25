#!/bin/bash
# Build the Mac app and put it in /Applications. Run it again to update.
set -euo pipefail

cd "$(dirname "$0")"
target=/Applications/WhatNext.app
build=DerivedData/install # Ignored by Git, and kept so that the next build is quick.
built=$build/Build/Products/Release/WhatNext.app
log=$build/build.log

mkdir -p "$build"
echo "Building What Next…"
if ! xcodebuild -project WhatNext.xcodeproj -scheme WhatNext -configuration Release \
    -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$build" -allowProvisioningUpdates build >"$log" 2>&1; then
    grep -E "error:" "$log" | sort -u >&2 || tail -20 "$log" >&2
    echo "The build failed, so nothing was installed. Full log: $PWD/$log" >&2
    exit 1
fi
codesign --verify --deep --strict "$built"

# Copied beside the old app first, so the old one is replaced only by a complete copy.
staged=$(mktemp -d /Applications/.whatnext.XXXXXX)
trap 'rm -rf "$staged"' EXIT
ditto "$built" "$staged/WhatNext.app"

# Only the installed copy is closed, not one that Xcode is running. Every edit is already saved.
running=$(pgrep -f "^$target/Contents/MacOS/WhatNext" || true)
if [ -n "$running" ]; then
    kill $running
    for _ in {1..50}; do pgrep -f "^$target/Contents/MacOS/WhatNext" >/dev/null || break; sleep 0.1; done
fi

if [ -e "$target" ]; then mv "$target" "$staged/old.app"; fi
mv "$staged/WhatNext.app" "$target"
rm -rf "$built" # Otherwise Spotlight and the widget gallery can pick this copy.

echo "Installed $target"
if [ -n "$running" ]; then open "$target"; fi
