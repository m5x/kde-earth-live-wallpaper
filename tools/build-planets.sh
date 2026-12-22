#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Produce the shipped maps of the Moon and the planets from Solar System Scope's textures (https://www.solarsystemscope.com/textures/, CC BY 4.0). Run it in
# the dev shell (ImageMagick, curl) with network access:
#
#     nix develop --command tools/build-planets.sh
#
# Each source in the table below is downloaded once into the git-ignored cache .scratch/planets/
# and verified against its pinned SHA-256 value and its pixel size on every run. The outputs: the
# night sky's Moon package/contents/textures/moon-sky.jpg, and the maps of the bodies shown instead
# of the Earth with Saturn's ring strip in package/contents/textures/planets/. The outputs carry no metadata and
# are byte-identical on every run; only the outputs are committed, never the downloads. Every
# output has its row in CREDITS.md (creator, licence, modification). See docs/renderer.md
# "Textures" and docs/development.md "Textures".
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

cache=.scratch/planets
out=package/contents/textures

# The pinned sources: name | URL | SHA-256.
base=https://www.solarsystemscope.com/textures/download
sources=(
    "8k_moon.jpg|$base/8k_moon.jpg|d1875bcec83588ca25e4802e576f6bb9f88b39e1e403cb41ff55867419c54796"
    "8k_mars.jpg|$base/8k_mars.jpg|4cc52149924abc6ae507d63032f994e1d42a55cb82c09e002d1a567ff66c23ee"
    "8k_jupiter.jpg|$base/8k_jupiter.jpg|0bd844bf20822c4e3e80882b077859833c0dac44c7e4e1e0cd63d1b1b6d43085"
    "8k_saturn.jpg|$base/8k_saturn.jpg|0d39a4a490c87c3edabe00a3881a29bb3418364178c79c534fe0986e97e09853"
    "8k_saturn_ring_alpha.png|$base/8k_saturn_ring_alpha.png|f1f826933c9ff87d64ecf0518d6256b8ed990b003722794f67e96e3d2b876ae4"
    "2k_mercury.jpg|$base/2k_mercury.jpg|5a5c80607f643496bac9a631e71957def35ed788895f18b678ac849c2b38e48a"
    "2k_venus_atmosphere.jpg|$base/2k_venus_atmosphere.jpg|225012ad4911730605c4e189ca2a3bf674fce50cc48aab4102b936b47d6991ac"
    "2k_uranus.jpg|$base/2k_uranus.jpg|d15239d46f82d3ea13d2b260b5b29b2a382f42f2916dae0694d0387b1204a09d"
    "2k_neptune.jpg|$base/2k_neptune.jpg|cb42ea82709741d28b0af44d8b283cbc6dbd0c521a7f0e1e1e010ade00977df6"
)

# The pixel size of each source: the "8k" files of Jupiter and Saturn are 4096x2048, the ring
# strip 8192x500.
declare -A source_size=(
    [8k_moon.jpg]=8192x4096 [8k_mars.jpg]=8192x4096 [8k_jupiter.jpg]=4096x2048 [8k_saturn.jpg]=4096x2048
    [8k_saturn_ring_alpha.png]=8192x500 [2k_mercury.jpg]=2048x1024 [2k_venus_atmosphere.jpg]=2048x1024
    [2k_uranus.jpg]=2048x1024 [2k_neptune.jpg]=2048x1024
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
for name in "${!source_size[@]}"; do
    got=$(dims "$cache/$name")
    [ "$got" = "${source_size[$name]}" ] || fail "$name is $got, expected ${source_size[$name]}"
done

# --- Produce the shipped files ------------------------------------------------------
# jpg <source> <WxH> <output>: resized in linear light (Lanczos), JPEG quality 86 with 4:2:0
# chroma subsampling, metadata stripped.
jpg() {
    magick "$1" -colorspace RGB -filter Lanczos -resize "$2!" -colorspace sRGB \
        -strip -sampling-factor 4:2:0 -quality 86 "$3"
}

# copyjpg <source> <output>: re-encoded at the source size, JPEG quality 86 with 4:2:0 chroma
# subsampling, metadata stripped.
copyjpg() {
    magick "$1" -strip -sampling-factor 4:2:0 -quality 86 "$2"
}

mkdir -p "$out/planets"
tmp="$cache/out"
rm -rf "$tmp"
mkdir -p "$tmp/planets"

# The Moon of the night sky: 8192x4096 -> 1024x512, resized as jpg() does, then its northern half (rows
# 0-255) and its southern half (rows 256-511) side by side: 2048 pixels wide the map stays out of Qt
# Quick's texture atlas with the same texels (docs/renderer.md "Textures"). The halves' edges lie on
# JPEG block boundaries (16 pixels with 4:2:0).
magick "$cache/8k_moon.jpg" -colorspace RGB -filter Lanczos -resize '1024x512!' -colorspace sRGB -strip \
    -crop 1024x256 +repage +append -sampling-factor 4:2:0 -quality 86 "$tmp/moon-sky.jpg"

# The bodies shown instead of the Earth (docs/decisions.md "Planets and Moon"): the Moon and Mars
# resized to 4096x2048, Jupiter and Saturn re-encoded at 4096x2048, Mercury, Venus (its atmosphere,
# as upstream), Uranus and Neptune re-encoded at 2048x1024.
jpg "$cache/8k_moon.jpg" 4096x2048 "$tmp/planets/moon.jpg"
jpg "$cache/8k_mars.jpg" 4096x2048 "$tmp/planets/mars.jpg"
copyjpg "$cache/8k_jupiter.jpg" "$tmp/planets/jupiter.jpg"
copyjpg "$cache/8k_saturn.jpg" "$tmp/planets/saturn.jpg"
copyjpg "$cache/2k_mercury.jpg" "$tmp/planets/mercury.jpg"
copyjpg "$cache/2k_venus_atmosphere.jpg" "$tmp/planets/venus.jpg"
copyjpg "$cache/2k_uranus.jpg" "$tmp/planets/uranus.jpg"
copyjpg "$cache/2k_neptune.jpg" "$tmp/planets/neptune.jpg"

# Saturn's ring: the rows averaged into a 2048x4 RGBA strip (u = radius from the inner to the outer
# edge, alpha = the ring's opacity), PNG without time chunks.
magick "$cache/8k_saturn_ring_alpha.png" -filter Box -resize '2048x4!' -strip \
    -define png:exclude-chunks=date,time -define png:compression-level=9 "PNG32:$tmp/planets/saturn-ring.png"

# Check the outputs' pixel sizes.
declare -A output_size=(
    [moon-sky.jpg]=2048x256 [planets/moon.jpg]=4096x2048 [planets/mars.jpg]=4096x2048
    [planets/jupiter.jpg]=4096x2048 [planets/saturn.jpg]=4096x2048 [planets/mercury.jpg]=2048x1024
    [planets/venus.jpg]=2048x1024 [planets/uranus.jpg]=2048x1024 [planets/neptune.jpg]=2048x1024
    [planets/saturn-ring.png]=2048x4
)
for file in "${!output_size[@]}"; do
    got=$(dims "$tmp/$file")
    [ "$got" = "${output_size[$file]}" ] || fail "$file is $got, expected ${output_size[$file]}"
done

for file in moon-sky.jpg planets/moon.jpg planets/mars.jpg planets/jupiter.jpg planets/saturn.jpg \
    planets/mercury.jpg planets/venus.jpg planets/uranus.jpg planets/neptune.jpg planets/saturn-ring.png; do
    cp "$tmp/$file" "$out/$file"
    printf 'build-planets: %-40s %10s bytes  %s  %s\n' "$out/$file" "$(stat -c %s "$out/$file")" \
        "$(magick identify -format '%wx%h' "$out/$file")" "$(sha256sum "$out/$file" | cut -d' ' -f1)"
done
echo "build-planets: done"
