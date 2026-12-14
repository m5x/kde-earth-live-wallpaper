#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Produce the shipped maps of the Moon and the planets in package/contents/textures/ from
# Solar System Scope's textures (https://www.solarsystemscope.com/textures/, CC BY 4.0). Run it in
# the dev shell (ImageMagick, curl) with network access:
#
#     nix develop --command tools/build-planets.sh
#
# Each source in the table below is downloaded once into the git-ignored cache .scratch/planets/
# and verified against its pinned SHA-256 value on every run. The outputs carry no metadata and
# are byte-identical on every run; only the outputs are committed, never the downloads. Every
# output has its row in CREDITS.md (creator, licence, modification). See docs/renderer.md
# "Textures" and docs/development.md "Textures".
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

cache=.scratch/planets
out=package/contents/textures

# The pinned sources: name | URL | SHA-256.
sources=(
    "8k_moon.jpg|https://www.solarsystemscope.com/textures/download/8k_moon.jpg|d1875bcec83588ca25e4802e576f6bb9f88b39e1e403cb41ff55867419c54796"
)

fail() {
    echo "build-planets: FAIL: $*" >&2
    exit 1
}

command -v magick >/dev/null || fail "magick (ImageMagick) not found; run in the dev shell"
command -v curl >/dev/null || fail "curl not found; run in the dev shell"

# --- Fetch the pinned sources -------------------------------------------------------
mkdir -p "$cache"
for entry in "${sources[@]}"; do
    IFS='|' read -r name url sum <<<"$entry"
    file="$cache/$name"
    if [ ! -f "$file" ]; then
        curl -sSfL -o "$file.part" "$url"
        mv "$file.part" "$file"
    fi
    got=$(sha256sum "$file" | cut -d' ' -f1)
    [ "$got" = "$sum" ] || fail "$name has sha256 $got, expected $sum"
done

dims() { magick identify -format '%wx%h' "$1"; }
[ "$(dims "$cache/8k_moon.jpg")" = 8192x4096 ] || fail "8k_moon.jpg is $(dims "$cache/8k_moon.jpg"), expected 8192x4096"

# --- Produce the shipped files ------------------------------------------------------
# jpg <source> <WxH> <output>: resized in linear light (Lanczos), JPEG quality 86 with 4:2:0
# chroma subsampling, metadata stripped.
jpg() {
    magick "$1" -colorspace RGB -filter Lanczos -resize "$2!" -colorspace sRGB \
        -strip -sampling-factor 4:2:0 -quality 86 "$3"
}

mkdir -p "$out"
tmp="$cache/out"
rm -rf "$tmp"
mkdir -p "$tmp"

# The Moon of the night sky: 8192x4096 -> 1024x512.
jpg "$cache/8k_moon.jpg" 1024x512 "$tmp/moon-sky.jpg"

for file in moon-sky.jpg; do
    cp "$tmp/$file" "$out/$file"
    printf 'build-planets: %-40s %10s bytes  %s  %s\n' "$out/$file" "$(stat -c %s "$out/$file")" \
        "$(magick identify -format '%wx%h' "$out/$file")" "$(sha256sum "$out/$file" | cut -d' ' -f1)"
done
echo "build-planets: done"
