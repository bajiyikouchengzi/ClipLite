#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
source Support/sparkle.sh
mkdir -p build/1.0.0
swiftc -j 4 -swift-version 5 -target "$(uname -m)-apple-macos14.0" \
  -F "$sparkleDir" -framework Sparkle -Xlinker -rpath -Xlinker "$sparkleDir" \
  -D TESTING Sources/*.swift Tests/{Smoke,Upgrade,Stability}.swift -o build/Smoke
./build/Smoke
