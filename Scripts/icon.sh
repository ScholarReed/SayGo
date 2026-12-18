#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
mkdir -p .artifacts
stage="$(mktemp -d .artifacts/icon.XXXXXXXX)"
iconset="${stage}/AppIcon.iconset"
mkdir -p "${iconset}"
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        edge="$((size * scale))"
        inset="$(((edge * 6 + 50) / 100))"
        inner="$((edge - inset * 2))"
        suffix=""
        if (( scale == 2 )); then suffix="@2x"; fi
        magick Resources/Artwork/Goldwing.png -resize "${inner}x${inner}" -background none -gravity center \
            -extent "${edge}x${edge}" "${iconset}/icon_${size}x${size}${suffix}.png"
    done
done
iconutil --convert icns --output "${stage}/AppIcon.icns" "${iconset}"
mv "${stage}/AppIcon.icns" Resources/AppIcon.icns
