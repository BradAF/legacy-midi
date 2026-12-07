#!/bin/zsh
# Compiles the app and driver without code signing, to check that everything builds. The
# result can't be installed (macOS requires signed drivers); use scripts/dev-install.sh for that.
set -euo pipefail
cd "$(dirname "$0")/.."

xcodegen generate --quiet
xcodebuild -project LegacyMIDI.xcodeproj -scheme LegacyMIDI -configuration "${CONFIG:-Release}" \
  -derivedDataPath build/unsigned \
  CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" \
  build
echo "Built build/unsigned/Build/Products/${CONFIG:-Release}/Legacy MIDI.app (unsigned)"
