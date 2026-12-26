#!/usr/bin/env bash
# Produce the shipped relief and ocean map, the two relief-and-water pictures and the bundled cloud map
# in package/contents/textures/ from Earth Now's texture files at a pinned commit and the exact water
# map tools/water/water-2004.png (the day and night maps come from tools/build-earth-maps.sh). Run it in
# the dev shell (ImageMagick, Node.js) with network access; git comes from the host:
#
#     nix develop --command tools/build-textures.sh
#
# The ocean mask is corrected from the shipped day map day.ktx (tools/ocean-mask.mjs): the Antarctic
# ice shelves, ice off North Greenland and on the Lena delta, dry land at the Aral Sea, at Lake Chad and
# in the Rann of Kutch, and many small islands are sea in the source. Run this script again whenever
# tools/build-earth-maps.sh has rebuilt day.ktx.
#
# The relief-and-water pictures relief-water.ktx and relief-water-coarse.ktx hold the red and green of
# normal.jpg and the water of the committed exact map (tools/water-map.mjs), which this script only
# reads. Run it again whenever tools/build-water-map.sh has rebuilt the exact map.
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
    [normal.jpg]=3fc43e9639c34e8223c4a871e3bdf5b2d52ee79f7e89ce3f28cba45d4cac031a
    [specular.jpg]=2df48906732d7a458b2d0a7cdec51a829262307c6bdee4cfdf079a4dd7c71c69
    [clouds.png]=bcfcb9e69d2ecd25b13716d72030c85151f3de5d30904c410a72c7270be51697
)
sources=(normal.jpg specular.jpg clouds.png)

fail() {
    echo "build-textures: FAIL: $*" >&2
    exit 1
}

command -v magick >/dev/null || fail "magick (ImageMagick) not found; run in the dev shell"
command -v git >/dev/null || fail "git not found"
command -v node >/dev/null || fail "node not found; run in the dev shell"
[ -f "$out/day.ktx" ] || fail "$out/day.ktx, which the ocean mask is corrected from, is missing"
[ -f tools/water/water-2004.png ] ||
    fail "tools/water/water-2004.png, the exact water map, is missing; restore it from git or run tools/build-water-map.sh"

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
for file in normal.jpg specular.jpg clouds.png; do
    [ "$(dims "$src/$file")" = 2048x1024 ] || fail "$file is $(dims "$src/$file"), expected 2048x1024"
done

# --- Produce the shipped files ------------------------------------------------------
mkdir -p "$out"
tmp="$scratch/out"
rm -rf "$tmp"
mkdir -p "$tmp"

# Normal + specular: R = normal R (tangent x), G = normal G (tangent y),
# B = specular R (ocean mask), corrected at the places of tools/ocean-mask.mjs. Lossless PNG keeps
# the channels independent.
magick "$src/normal.jpg" -colorspace sRGB -separate +channel "$tmp/normal-%d.png"
magick "$src/specular.jpg" -colorspace sRGB -channel R -separate +channel "$tmp/specular-r.png"
magick "$tmp/normal-0.png" "$tmp/normal-1.png" "$tmp/specular-r.png" \
    -set colorspace sRGB -combine -type TrueColor -depth 8 "rgb:$tmp/combined.rgb"
node tools/ocean-mask.mjs "$tmp/combined.rgb" "$out/day.ktx" "$tmp/corrected.rgb"
magick -size 2048x1024 -depth 8 "rgb:$tmp/corrected.rgb" -set colorspace sRGB -type TrueColor -depth 8 -strip \
    -define png:exclude-chunks=date,time -define png:compression-level=9 \
    "PNG24:$tmp/normal-specular.png"

# Relief and water: R = normal R, G = normal G, alpha = the water of the exact map, a fine and a coarse
# packed pyramid, BC3.
node tools/water-map.mjs "$tmp/combined.rgb" "$tmp/relief-water.ktx" "$tmp/relief-water-coarse.ktx"
declare -A ktx_bytes=([relief-water.ktx]=12582980 [relief-water-coarse.ktx]=1769540)
for file in "${!ktx_bytes[@]}"; do
    size=$(stat -c %s "$tmp/$file")
    [ "$size" = "${ktx_bytes[$file]}" ] || fail "$file has $size bytes, expected ${ktx_bytes[$file]}"
done

# Static clouds: the grey value is clouds.png's alpha (coverage); greyscale JPEG q90.
magick "$src/clouds.png" -alpha extract -colorspace Gray -type Grayscale -depth 8 -strip \
    -quality 90 "$tmp/clouds.jpg"

for file in normal-specular.png clouds.jpg; do
    cp "$tmp/$file" "$out/$file"
    printf 'build-textures: %-52s %10s bytes  %s\n' "$out/$file" "$(stat -c %s "$out/$file")" \
        "$(magick identify -format '%wx%h %[channels]' "$out/$file")"
done
for file in relief-water.ktx relief-water-coarse.ktx; do
    cp "$tmp/$file" "$out/$file"
    printf 'build-textures: %-52s %10s bytes  %s\n' "$out/$file" "$(stat -c %s "$out/$file")" \
        "$(sha256sum "$out/$file" | cut -d' ' -f1)"
done
echo "build-textures: done"
