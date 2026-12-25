#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
source Support/sparkle.sh
version="$(plutil -extract CFBundleShortVersionString raw Support/Info.plist)"
directory="$PWD/build/$version"
app="$directory/ClipLite.app"
architectures=("$(uname -m)")
if [[ "${1:-}" == "--universal" ]]; then
  architectures=(arm64 x86_64)
fi

# 每次使用干净的应用目录，避免把旧版框架或调试文件带进发布包。
mkdir -p "$directory" build/ClipLite.iconset
stage="$(mktemp -d "$directory/compile.XXXXXXXX")"
contents="$stage/ClipLite.app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources" "$contents/Frameworks"
cp Support/Info.plist "$contents/Info.plist"
cp LICENSE "$contents/Resources/LICENSE"
cp "$sparkleDir/LICENSE" "$contents/Resources/Sparkle-LICENSE.txt"
ditto "$sparkleDir/Sparkle.framework" "$contents/Frameworks/Sparkle.framework"
swift Support/Icon.swift build/ClipLite.iconset
iconutil -c icns build/ClipLite.iconset -o "$contents/Resources/ClipLite.icns"

binaries=()
for arch in "${architectures[@]}"; do
  binary="$stage/ClipLite-$arch"
  swiftc -j 4 -swift-version 5 -O -target "$arch-apple-macos14.0" \
    -F "$sparkleDir" -framework Sparkle -Xlinker -rpath -Xlinker '@executable_path/../Frameworks' \
    Sources/*.swift -o "$binary"
  binaries+=("$binary")
done
lipo -create "${binaries[@]}" -output "$contents/MacOS/ClipLite"
codesign --force --sign - "$stage/ClipLite.app"
codesign --verify --deep --strict "$stage/ClipLite.app"
if [[ -e "$app" ]]; then
  mv "$app" "$stage/previous.app"
fi
mv "$stage/ClipLite.app" "$app"
rm -r "$stage"
echo "$app"
