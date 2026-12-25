#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
version="$(plutil -extract CFBundleShortVersionString raw Support/Info.plist)"
directory="$PWD/build/$version"
app="$directory/ClipLite.app"
output="$directory/ClipLite-$version-$(uname -m)"
# 生成安装包前先核对版本，防止误打包旧的构建产物。
[[ "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" == "$version" ]]
codesign --verify --strict "$app"
plutil -lint "$app/Contents/Info.plist"
ditto -c -k --keepParent "$app" "$output.zip"
unzip -tq "$output.zip"

# 安装镜像只包含当前签名的应用与应用程序目录快捷方式，不包含测试数据。
stage="$(mktemp -d "$directory/installer.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/ClipLite.app"
ln -s /Applications "$stage/Applications"
hdiutil create -ov -volname "ClipLite $version" -srcfolder "$stage" -format UDZO "$output.dmg"
hdiutil verify "$output.dmg"
# 校验和只包含文件名，复制到另一台 Mac 后也可验证。
(
  cd "$directory"
  shasum -a 256 "${output:t}.zip" "${output:t}.dmg" > SHA256SUMS
  shasum -a 256 -c SHA256SUMS
)
