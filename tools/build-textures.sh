#!/usr/bin/env bash
# Produce the shipped v1 texture set in package/contents/textures/ from Earth Now's
# texture files at a pinned commit. Run it in the dev shell (ImageMagick) with network
# access; git comes from the host:
#
#     nix develop --command tools/build-textures.sh
#
# The sources are fetched into the git-ignored scratch directory .scratch/textures/
# and verified against pinned SHA-256 values. The outputs are byte-identical on every
# run; only the outputs are committed, never the downloads. See docs/renderer.md and
# CREDITS.md.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

upstream_url=https://github.com/Hensobo/earth-now
upstream_commit=3688d667ab5c31df7db08966ccb49c839b381006
scratch=.scratch/textures
out=package/contents/textures

# SHA-256 of each source file at the pinned commit.
declare -A source_sha256=(
    [day.jpg]=d5ea00b61f0b0fbf212eafee54ec756d374ef375ed3c1d1a3375a81236cc4f74
    [night.jpg]=32fe7e4b20533155f25add8aba1fb6a99d25d6114bda576b0f31ff969b4c48e5
    [normal.jpg]=3fc43e9639c34e8223c4a871e3bdf5b2d52ee79f7e89ce3f28cba45d4cac031a
    [specular.jpg]=2df48906732d7a458b2d0a7cdec51a829262307c6bdee4cfdf079a4dd7c71c69
    [clouds.png]=bcfcb9e69d2ecd25b13716d72030c85151f3de5d30904c410a72c7270be51697
)
sources=(day.jpg night.jpg normal.jpg specular.jpg clouds.png)

fail() {
    echo "build-textures: FAIL: $*" >&2
    exit 1
}

command -v magick >/dev/null || fail "magick (ImageMagick) not found; run in the dev shell"
command -v git >/dev/null || fail "git not found"

# --- Fetch the pinned sources -------------------------------------------------------
mkdir -p "$scratch/src"
repo="$scratch/repo"
if [ ! -d "$repo/.git" ]; then
    git init -q "$repo"
    git -C "$repo" remote add origin "$upstream_url"
    # Partial clone: fetch the commit's trees now and only the blobs read below.
    git -C "$repo" config remote.origin.promisor true
    git -C "$repo" config remote.origin.partialclonefilter blob:none
fi
if ! git -C "$repo" cat-file -e "$upstream_commit^{commit}" 2>/dev/null; then
    git -C "$repo" fetch -q --depth 1 --filter=blob:none origin "$upstream_commit"
fi
for file in "${sources[@]}"; do
    git -C "$repo" cat-file blob "$upstream_commit:web/textures/$file" >"$scratch/src/$file"
    sum=$(sha256sum "$scratch/src/$file" | cut -d' ' -f1)
    [ "$sum" = "${source_sha256[$file]}" ] ||
        fail "$file has sha256 $sum, expected ${source_sha256[$file]}"
done

src="$scratch/src"
dims() { magick identify -format '%wx%h' "$1"; }
[ "$(dims "$src/day.jpg")" = 8192x4096 ] || fail "day.jpg is $(dims "$src/day.jpg"), expected 8192x4096"
[ "$(dims "$src/night.jpg")" = 4096x2048 ] || fail "night.jpg is $(dims "$src/night.jpg"), expected 4096x2048"
for file in normal.jpg specular.jpg clouds.png; do
    [ "$(dims "$src/$file")" = 2048x1024 ] || fail "$file is $(dims "$src/$file"), expected 2048x1024"
done

# --- Produce the shipped files ------------------------------------------------------
mkdir -p "$out"
tmp="$scratch/out"
rm -rf "$tmp"
mkdir -p "$tmp"

# Day map: 8192x4096 -> 4096x2048, filtered in linear light, JPEG quality 90.
magick "$src/day.jpg" -colorspace RGB -filter Lanczos -resize '4096x2048!' -colorspace sRGB \
    -strip -sampling-factor 4:2:0 -quality 90 "$tmp/day.jpg"

# Night lights: the source is already 4096x2048 and sRGB-encoded; it is converted to linear
# light (8-bit) and stored as a lossless PNG, so the mip chain Qt builds on the stored values
# and the GPU's filtering average linear light (docs/renderer.md "Colour"). The PNG has no
# colour chunks, so no decoder re-applies a gamma.
magick "$src/night.jpg" -colorspace RGB -depth 8 -strip -define png:exclude-chunks=date,time \
    -define png:compression-level=9 "PNG24:$tmp/night-linear.png"

# Normal + specular: R = normal R (tangent x), G = normal G (tangent y),
# B = specular R (ocean mask). Lossless PNG keeps the channels independent.
magick "$src/normal.jpg" -colorspace sRGB -separate +channel "$tmp/normal-%d.png"
magick "$src/specular.jpg" -colorspace sRGB -channel R -separate +channel "$tmp/specular-r.png"
magick "$tmp/normal-0.png" "$tmp/normal-1.png" "$tmp/specular-r.png" \
    -set colorspace sRGB -combine -type TrueColor -depth 8 -strip \
    -define png:exclude-chunks=date,time -define png:compression-level=9 \
    "PNG24:$tmp/normal-specular.png"

# Static clouds: the grey value is clouds.png's alpha (coverage); greyscale JPEG q90.
magick "$src/clouds.png" -alpha extract -colorspace Gray -type Grayscale -depth 8 -strip \
    -quality 90 "$tmp/clouds.jpg"

for file in day.jpg night-linear.png normal-specular.png clouds.jpg; do
    cp "$tmp/$file" "$out/$file"
    printf 'build-textures: %-40s %10s bytes  %s\n' "$out/$file" "$(stat -c %s "$out/$file")" \
        "$(magick identify -format '%wx%h %[channels]' "$out/$file")"
done
echo "build-textures: done"
