#!/bin/bash
# Builds "Sleep Queue.app" into a folder.
# Usage: scripts/build.sh FOLDER [ARCHITECTURE...]   (this Mac's own architecture if none is given)
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$1"
shift
[ $# -gt 0 ] || set -- "$(uname -m)"
version="$(bash "$root/scripts/version.sh")"
app="$out/Sleep Queue.app"
parts="$(mktemp -d)"
trap 'rm -rf "$parts"' EXIT

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$root/Resources/"* "$app/Contents/Resources/"
built=()
for arch in "$@"; do
  swiftc -O -swift-version 5 -target "$arch-apple-macos12.0" -o "$parts/$arch" "$root/Sources/"*.swift
  built+=("$parts/$arch")
done
lipo -create "${built[@]}" -output "$app/Contents/MacOS/SleepQueue"
cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Sleep Queue</string>
<key>CFBundleIdentifier</key><string>io.github.gergith.sleepqueue</string>
<key>CFBundleExecutable</key><string>SleepQueue</string>
<key>CFBundleIconFile</key><string>Icon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>LSMinimumSystemVersion</key><string>12.0</string>
<key>LSUIElement</key><true/>
<key>CFBundleURLTypes</key><array><dict>
<key>CFBundleURLName</key><string>io.github.gergith.sleepqueue</string>
<key>CFBundleURLSchemes</key><array><string>sleepqueue</string></array>
</dict></array>
</dict></plist>
P
codesign --force --sign - "$app"
echo "Built $app ($version)"
