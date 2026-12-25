#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
source Support/sparkle.sh
account="local.cliplite.ClipLite.updates"
plist="$PWD/Support/Info.plist"
version="$(plutil -extract CFBundleShortVersionString raw "$plist")"
build="$(plutil -extract CFBundleVersion raw "$plist")"
identifier="$(plutil -extract CFBundleIdentifier raw "$plist")"
minimum="$(plutil -extract LSMinimumSystemVersion raw "$plist")"
directory="$PWD/build/$version"
base="ClipLite-$version-universal"
zip="$directory/$base.zip"
feed="$directory/appcast.xml"
release="https://github.com/bajiyikouchengzi/ClipLite/releases"
tool="$sparkleDir/bin/sign_update"

# 只有维护者在发布时需要钥匙串中的私钥，普通构建不访问它。
if [[ "$("$sparkleDir/bin/generate_keys" --account "$account" -p)" != "$(plutil -extract SUPublicEDKey raw "$plist")" ]]; then
  echo "更新签名公钥与应用配置不一致，请检查钥匙串。" >&2
  exit 1
fi
cd "$directory"
shasum -a 256 -c SHA256SUMS
# 从最终 ZIP 重新检查版本、架构和嵌套签名，不给过期构建签名。
scratch="$(mktemp -d "$directory/verify.XXXXXXXX")"
trap 'rm -r "$scratch"' EXIT
ditto -x -k "$zip" "$scratch"
app="$scratch/ClipLite.app"
cmp "$app/Contents/Info.plist" "$plist"
lipo "$app/Contents/MacOS/ClipLite" -verify_arch arm64
lipo "$app/Contents/MacOS/ClipLite" -verify_arch x86_64
codesign --verify --deep --strict "$app"
signature="$("$tool" --account "$account" -p "$zip")"
"$tool" --account "$account" --verify "$zip" "$signature"

# 更新源随 Latest Release 切换，具体安装包始终指向不可混用的版本路径。
cat > "$scratch/appcast.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>ClipLite</title>
    <sparkle:bundleIdentifier>$identifier</sparkle:bundleIdentifier>
    <item>
      <title>ClipLite $version</title>
      <link>$release/tag/v$version</link>
      <description><![CDATA[<p><a href="$release/tag/v$version">查看版本说明</a></p><p>安装会重启 ClipLite。请先保存正在编辑的内容；未开启持久化的历史会在退出时清空。</p>]]></description>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$minimum</sparkle:minimumSystemVersion>
      <enclosure url="$release/download/v$version/$base.zip"
                 length="$(stat -f '%z' "$zip")" type="application/octet-stream"
                 sparkle:edSignature="$signature"/>
    </item>
  </channel>
</rss>
EOF
"$tool" --account "$account" "$scratch/appcast.xml"
"$tool" --account "$account" --verify "$scratch/appcast.xml"
xmllint --noout "$scratch/appcast.xml"
mv "$scratch/appcast.xml" "$feed"
shasum -a 256 "$base.zip" "$base.dmg" appcast.xml > SHA256SUMS
shasum -a 256 -c SHA256SUMS
