#!/bin/zsh
# 由构建、测试和发布脚本在项目根目录加载，同一版本使用相同的框架和签名工具。
sparkleVersion="2.11.1"
sparkleDir="$PWD/build/Sparkle-$sparkleVersion"
sparkleArchive="$sparkleDir/sparkle.tar.xz"
sparkleSHA="d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98"
mkdir -p "$sparkleDir"

if [[ ! -f "$sparkleArchive" ]]; then
  download="$(mktemp "$sparkleDir/download.XXXXXXXX")"
  curl -fsSL --proto '=https' --retry 2 --max-time 240 \
    "https://github.com/sparkle-project/Sparkle/releases/download/$sparkleVersion/Sparkle-$sparkleVersion.tar.xz" \
    -o "$download"
  echo "$sparkleSHA  $download" | shasum -a 256 -c -
  mv "$download" "$sparkleArchive"
fi

# 每次从已验证的归档提取，避免使用未验证的缓存工具签名。
echo "$sparkleSHA  $sparkleArchive" | shasum -a 256 -c -
tar -xJf "$sparkleArchive" -C "$sparkleDir" Sparkle.framework bin LICENSE
codesign --verify --deep --strict "$sparkleDir/Sparkle.framework"
