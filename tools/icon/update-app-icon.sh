#!/bin/zsh
# Redraws the icon and regenerates every size in App/Resources/Assets.xcassets/AppIcon.appiconset.
set -euo pipefail
cd "$(dirname "$0")/../.."
swift tools/icon/make-icon.swift tools/icon/icon-1024.png
SET=App/Resources/Assets.xcassets/AppIcon.appiconset
for size in 16 32 128 256 512; do
  for scale in 1 2; do
    px=$((size * scale))
    sips -z $px $px tools/icon/icon-1024.png --out "$SET/icon_${size}x${size}@${scale}x.png" >/dev/null
  done
done
echo "Updated $SET"
