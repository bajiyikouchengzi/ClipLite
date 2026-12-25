#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
mkdir -p build/1.0.0
swiftc -j 4 -swift-version 5 -target "$(uname -m)-apple-macos14.0" \
  -D TESTING Sources/*.swift Tests/{Smoke,Upgrade,Stability}.swift -o build/Smoke
./build/Smoke
