#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
version="$(plutil -extract CFBundleShortVersionString raw Support/Info.plist)"
app="build/$version/ClipLite.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/ClipLite.iconset
cp Support/Info.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/LICENSE"
swift Support/Icon.swift build/ClipLite.iconset
iconutil -c icns build/ClipLite.iconset -o "$app/Contents/Resources/ClipLite.icns"
swiftc -j 4 -swift-version 5 -O -target "$(uname -m)-apple-macos14.0" \
  Sources/*.swift -o "$app/Contents/MacOS/ClipLite"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$PWD/$app"
