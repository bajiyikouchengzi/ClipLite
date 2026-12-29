#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
source Support/sparkle.sh

# 独立构建，长时间测试不纳入日常 CI。
swiftc -j 4 -swift-version 5 -O -target "$(uname -m)-apple-macos14.0" \
  -F "$sparkleDir" -framework Sparkle -Xlinker -rpath -Xlinker "$sparkleDir" \
  -D TESTING Sources/*.swift Tests/Soak.swift -o build/Soak
./build/Soak "${1:-180}"
