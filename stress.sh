#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
source Support/sparkle.sh

# 每个场景独立进程，避免把前一组的内存峰值算到下一组。
swiftc -j 4 -swift-version 5 -O -target "$(uname -m)-apple-macos14.0" \
  -F "$sparkleDir" -framework Sparkle -Xlinker -rpath -Xlinker "$sparkleDir" \
  -D TESTING Sources/*.swift Tests/Stress.swift -o build/Stress
if (( $# == 0 )); then
  set -- TEXT_20M TEXT_50M BOSS_10K BOSS_100K MILLION MEDIA_1K FILE_1K EXTREME_LIMIT BURST_50MS PRIVACY
fi
for scenario in "$@"; do
  if [[ "$scenario" == SOAK_24H ]]; then
    ./soak.sh 86400
  else
    ./build/Stress "$scenario"
  fi
done
