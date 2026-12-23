#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Produce the shipped day and night maps of the Earth, package/contents/textures/day.ktx and
# night-linear.ktx, from NASA's Blue Marble Next Generation (October 2004) and Black Marble 2016.
# Run it by hand in the dev shell (ImageMagick, Node.js, curl) with network access:
#
#     nix develop --command tools/build-earth-maps.sh
#
# Each source is downloaded once into the git-ignored cache .scratch/earth-maps/ and verified against
# its pinned SHA-256 value and its pixel size on every run, before anything is built. Both maps are
# resized to 8192x4096 in linear light, packed with their mip levels into one 8192x6144 picture and
# encoded as BC1 by tools/bc1.mjs: the day map as sRGB BC1, the night map in linear light. The outputs
# are byte-identical on every run; only they are committed, never the downloads. The uncompressed
# 8192x4096 maps stay in the cache (day-8k.png, night-8k-linear.png) for tools/night-lights-model.mjs.
# The resize needs about 5 GB of memory. See docs/renderer.md "Textures", docs/development.md
# "Textures" and CREDITS.md.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

cache=.scratch/earth-maps
out=package/contents/textures

# The pinned sources: name | URL | pixel size | SHA-256.
base=https://assets.science.nasa.gov/content/dam/science/esd/eo/images
sources=(
    "world.topo.bathy.200410.3x21600x10800.jpg|$base/bmng/bmng-topography-bathymetry/october/world.topo.bathy.200410.3x21600x10800.jpg|21600x10800|af9bea6c86e684923d72842e629be0a9401d0d4f0cb76411199c8519519114ce"
    "BlackMarble_2016_3km.jpg|$base/imagerecords/144000/144898/BlackMarble_2016_3km.jpg|13500x6750|230aac448ae68c358be433dd518888cccb3a85ccf66f7b44326441c324ad6725"
)
day_source="$cache/world.topo.bathy.200410.3x21600x10800.jpg"
night_source="$cache/BlackMarble_2016_3km.jpg"

fail() {
    echo "build-earth-maps: FAIL: $*" >&2
    exit 1
}

for tool in magick curl node; do
    command -v "$tool" >/dev/null || fail "$tool not found; run in the dev shell"
done

# --- Fetch the pinned sources -------------------------------------------------------
mkdir -p "$cache"
for entry in "${sources[@]}"; do
    IFS='|' read -r name url size sum <<<"$entry"
    file="$cache/$name"
    if [ ! -f "$file" ]; then
        curl -sSfL -o "$file.part" "$url"
        mv "$file.part" "$file"
    fi
    got=$(sha256sum "$file" | cut -d' ' -f1)
    [ "$got" = "$sum" ] || fail "$name has sha256 $got, expected $sum"
    got=$(magick identify -format '%wx%h' "$file")
    [ "$got" = "$size" ] || fail "$name is $got, expected $size"
done

# --- Resize to 8192x4096 in linear light (Lanczos) ----------------------------------
tmp="$cache/out"
rm -rf "$tmp"
mkdir -p "$tmp"
png=(-depth 8 -strip -define png:exclude-chunks=date,time -define png:compression-level=1)
limits=(-limit memory 12GiB -limit map 16GiB)

# Day map: back to sRGB.
magick "${limits[@]}" "$day_source" -colorspace RGB -filter Lanczos -resize '8192x4096!' -colorspace sRGB \
    "${png[@]}" "PNG24:$cache/day-8k.png"
# Night map: stays in linear light, as the shader reads it.
magick "${limits[@]}" "$night_source" -colorspace RGB -filter Lanczos -resize '8192x4096!' \
    "${png[@]}" "PNG24:$cache/night-8k-linear.png"

# --- Pack the mip levels, encode as BC1, write KTX 1.1 -------------------------------
node --input-type=module - "$cache" "$tmp" <<'JS'
import { execFileSync } from "node:child_process";
import { writeFileSync } from "node:fs";
import { GL_COMPRESSED_RGB_S3TC_DXT1_EXT, GL_COMPRESSED_SRGB_S3TC_DXT1_EXT, GL_RGB, encodeBc1, packPyramid } from "./tools/bc1.mjs";
import { ktx1 } from "./tools/sky/milkyway.mjs";

const WIDTH = 8192, LAST_LEVEL = 9;   // the last level is 16 texels wide
const [cache, out] = process.argv.slice(2);
for (const [source, name, srgb] of [["day-8k.png", "day.ktx", true], ["night-8k-linear.png", "night-linear.ktx", false]]) {
    const px = execFileSync("magick", [`${cache}/${source}`, "-depth", "8", "rgb:-"], { maxBuffer: 2 ** 28 });
    const map = packPyramid(px, WIDTH, LAST_LEVEL, srgb);
    const format = srgb ? GL_COMPRESSED_SRGB_S3TC_DXT1_EXT : GL_COMPRESSED_RGB_S3TC_DXT1_EXT;
    const start = Date.now(), blocks = encodeBc1(map.px, map.w, map.h);
    console.log(`build-earth-maps: ${name} encoded in ${((Date.now() - start) / 1000).toFixed(1)} s`);
    writeFileSync(`${out}/${name}`, ktx1(map.w, map.h, format, GL_RGB, blocks));
}
JS

for file in day.ktx night-linear.ktx; do
    size=$(stat -c %s "$tmp/$file")
    [ "$size" = 25165892 ] || fail "$file has $size bytes, expected 25165892"
done
for file in day.ktx night-linear.ktx; do
    mv "$tmp/$file" "$out/$file"
    printf 'build-earth-maps: %-48s %10s bytes  %s\n' "$out/$file" "$(stat -c %s "$out/$file")" \
        "$(sha256sum "$out/$file" | cut -d' ' -f1)"
done
echo "build-earth-maps: done"
