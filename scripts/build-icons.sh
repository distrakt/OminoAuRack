#!/usr/bin/env bash
set -euo pipefail

# Compiles 1024x1024 source PNGs in Icons/ into macOS .icns files inside the
# built app bundle's Resources directory using built-in sips + iconutil.
#
# Usage:
#   ./scripts/build-icons.sh <icons-src-dir> <output-resources-dir>

SRC_DIR="${1:?Missing source icons directory}"
OUT_DIR="${2:?Missing output Resources directory}"

mkdir -p "$OUT_DIR"

build_icns() {
    local name="$1"
    local src_png="$SRC_DIR/${name}.png"
    local out_icns="$OUT_DIR/${name}.icns"

    if [[ ! -f "$src_png" ]]; then
        echo "Error: Icon source not found: $src_png" >&2
        exit 1
    fi

    # Skip work if output is already newer than source PNG
    if [[ -f "$out_icns" && "$out_icns" -nt "$src_png" ]]; then
        return 0
    fi

    local tmp_dir
    tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/omino-iconset.XXXXXX")"
    local iconset="$tmp_dir/${name}.iconset"
    mkdir -p "$iconset"
    trap 'rm -rf "$tmp_dir"' RETURN

    sips -z 16 16     "$src_png" --out "$iconset/icon_16x16.png"      >/dev/null
    sips -z 32 32     "$src_png" --out "$iconset/icon_16x16@2x.png"   >/dev/null
    sips -z 32 32     "$src_png" --out "$iconset/icon_32x32.png"      >/dev/null
    sips -z 64 64     "$src_png" --out "$iconset/icon_32x32@2x.png"   >/dev/null
    sips -z 128 128   "$src_png" --out "$iconset/icon_128x128.png"    >/dev/null
    sips -z 256 256   "$src_png" --out "$iconset/icon_128x128@2x.png" >/dev/null
    sips -z 256 256   "$src_png" --out "$iconset/icon_256x256.png"    >/dev/null
    sips -z 512 512   "$src_png" --out "$iconset/icon_256x256@2x.png" >/dev/null
    sips -z 512 512   "$src_png" --out "$iconset/icon_512x512.png"    >/dev/null
    sips -z 1024 1024 "$src_png" --out "$iconset/icon_512x512@2x.png" >/dev/null

    iconutil -c icns "$iconset" -o "$out_icns"
}

build_icns "AppIcon"
build_icns "DocumentIcon"
