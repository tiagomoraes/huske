#!/usr/bin/env bash
# Export PNG renders of Huske.icon with Apple's own renderer (ictool, shipped
# inside Icon Composer in Xcode 26+), one per appearance:
#   Default, Dark, ClearLight, ClearDark, TintedLight, TintedDark
#
#   design/icon/export.sh [out-dir] [size] [design-generation]
#
# Defaults: design/icon/renders, 1024 px, the running Xcode's generation.
# Pass 26 as the third argument to see the macOS/iOS 26 rendering.
# iOS and macOS renders are identical for this icon (one shared "squares" design).
# Clear renders come out over ictool's neutral grey, not a wallpaper; on a
# device the wallpaper shows through. Tinted renders use one sample tint.
set -euo pipefail
cd "$(dirname "$0")"

OUT="${1:-renders}"
SIZE="${2:-1024}"
GEN="${3:-}"
ICTOOL="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
[[ -x "$ICTOOL" ]] || { echo "error: ictool not found (needs Xcode 26 or newer): $ICTOOL" >&2; exit 1; }

mkdir -p "$OUT"
for rendition in Default Dark ClearLight ClearDark TintedLight TintedDark; do
    args=(Huske.icon --export-image --output-file "$OUT/huske-$rendition.png"
          --platform iOS --rendition "$rendition" --width "$SIZE" --height "$SIZE" --scale 1)
    [[ "$rendition" == Tinted* ]] && args+=(--tint-color 0.55 --tint-strength 0.75)
    [[ -n "$GEN" ]] && args+=(--design-generation "$GEN")
    "$ICTOOL" "${args[@]}" >/dev/null
    echo "  $OUT/huske-$rendition.png"
done
