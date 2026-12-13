#!/bin/bash
set -eu
cd "$(dirname "$0")"
stage=$(mktemp -d)
bundle="$stage/栖窗.app"
app="$bundle/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
swiftc -O -whole-module-optimization -enable-bare-slash-regex -target arm64-apple-macos14.0 -module-cache-path /private/tmp/qichuang-cache Sources/*.swift -o "$app/MacOS/Habitat"
cp Info.plist "$app/"
cp Habitat.icns "$app/Resources/"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
ditto -c -k --keepParent "$bundle" "栖窗.zip"
echo "$bundle"
