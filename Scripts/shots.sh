#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
export SAYGO_SHOTS="$PWD/.artifacts/shots"
mkdir -p "$SAYGO_SHOTS"
swift test --filter VisualTests
