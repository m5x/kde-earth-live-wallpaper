#!/usr/bin/env bash
# Headless render tests: renders the assembled EarthView (build/package, see
# tools/build.sh) under Mesa llvmpipe on Xvfb with the xcb platform plugin and the
# OpenGL RHI. Every test file tests/render/tst_*.qml runs, one after another, on the one
# display: tests/render/tst_earthview.qml asserts rendered pixels and saves one grab per
# reference case and orientation as build/render/<case>-<orientation>.png;
# tests/render/tst_skytextures.qml checks that the shipped BC1 Milky Way map loads;
# tests/render/tst_starfield.qml asserts the night sky's star field against the star
# catalogue, which this script decodes from the assembled star table into
# build/render/fixtures/stars.mjs (tests/render/stars-fixture.mjs);
# tests/render/tst_skylabels.qml asserts the constellation figures, names and deep-sky objects
# against the figure segments, which this script decodes from the assembled line table into
# build/render/fixtures/lines.mjs (tests/render/lines-fixture.mjs), and against skylayout.mjs;
# tests/render/tst_milkyway.qml asserts the Milky Way against fixture maps that this script
# writes as BC1 KTX files (tests/render/milkyway-fixtures.mjs);
# tests/render/tst_detailtiles.qml asserts the detail window of the close views (placement, edges, blend,
# minification, relief, water, folders without usable tiles) on generated tile folders
# (tests/render/detail-fixtures.mjs) and saves one grab per reference case and orientation as
# build/render/detail-<case>-<orientation>.png;
# tests/render/tst_eclipse.qml asserts the solar eclipse's umbra against NASA's greatest-eclipse
# point in 3840×2160 and 2160×3840 frames and saves its grabs in build/render/eclipse-4k/, which
# are not compared with references; tests/render/tst_pyramid.qml asserts the Earth's 8K maps (loading,
# the pyramid's levels, their borders, the ±180° meridian, city lights at 4K, water smaller than a pixel) on the
# fixture pyramids of tests/render/pyramid-fixtures.mjs and tests/render/water-fixtures.mjs and saves one
# grab per reference case and orientation as build/render/maps-<case>-<orientation>.png; tests/render/tst_earthmoon.qml asserts the Earth & Moon view
# (geometry, the Moon over the stars, lunar eclipses) and saves its assertion grabs in
# build/render/earth-moon-4k/, also not compared; tests/render/tst_bodies.qml asserts the bodies
# shown instead of the Earth against fixture body maps that this script writes into
# build/render/fixtures/planets/ (and a checkerboard Jupiter map into planets-checker/ for the band
# flow) and saves one grab per body case and orientation as
# build/render/body-<case>-<orientation>.png; tests/render/tst_sun.qml asserts the Sun (limb
# darkening, granulation, corona, the picture of the disc found by the limb rule in
# build/render/fixtures/sun-disc.png, sdo-disc.png and sdo-nodisc.png, written by this script) and
# saves one grab per reference case and orientation as build/render/sun-<case>-<orientation>.png
# (sun-image-<case>-<orientation>.png with the SDO-like picture); tests/render/tst_aurora.qml
# asserts the auroras (identity with the term off, the day side, the cap, the oval, the limb, the
# seams, the Earth & Moon view, the other bodies) in 3840×2160 and 2160×3840 frames on grid
# pictures this script writes (build/render/fixtures/aurora-k0.bmp, aurora-k7.bmp and their cap
# bounds in aurora-fixtures.mjs), saves its 4K grabs in build/render/aurora-4k/, not compared, and
# one grab per reference case and orientation as build/render/aurora-<case>-<orientation>.png;
# tests/render/tst_iss.qml asserts the space station's marker, label and path (their places, the
# globe in front of them, the frame's edges, the names that give way, nothing without an orbit) with a
# fixed element set and saves one grab per reference case and orientation as
# build/render/iss-<case>-<orientation>.png; tests/render/tst_issmodel.qml asserts the station's model
# alone on black (which triangle hides which, its outline and the layer's rectangle in 24 poses, its light)
# on tables this script writes into build/render/fixtures/ (tests/render/issmodel-fixture.mjs) and saves
# one grab per view, in the Sun and in the Earth's shadow, as
# build/render/iss-model-<view>-<light>-landscape.png; tests/render/tst_issviews.qml asserts the two ISS
# views (the station's place, the path only in issAbove and behind the station, no marker and no label) and
# saves one grab per reference case and orientation as
# build/render/iss-<chase|above>-<light>-<orientation>.png; tests/render/tst_clouds.qml asserts the
# globe shader's sampling of cloud maps (packed maps against the whole ones, the fade towards the poles, the soft
# filter of enlarged clouds) on maps this script writes into build/render/fixtures/
# (tests/render/clouds-fixtures.mjs), which it reads with XMLHttpRequest. The script then compares every grab directly in
# build/render/ with tests/render/reference/<case>-<orientation>.png. The X screen is
# 3840×3840 at 24 bits, large enough for the 4K frames in both orientations. The X server
# picks its own free display, so runs in several worktrees at the same time do not share or
# stop each other's display.
#
# Usage: tools/render-test.sh [--update-reference]
#   --update-reference  copy every fresh grab over its reference image (inspect them
#                       visually before committing).
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

update=0
case "${1:-}" in
    "") ;;
    --update-reference) update=1 ;;
    *)
        echo "usage: tools/render-test.sh [--update-reference]" >&2
        exit 2
        ;;
esac

reference_dir=tests/render/reference
render_dir=build/render
fixture_dir="$render_dir/fixtures"
log="$render_dir/render.log"
xvfb_log="$render_dir/xvfb.log"

# Pixel tolerance: a pixel differs when any channel differs by more than 2 % of
# full scale; at most 0.5 % of all pixels may differ.
channel_tolerance=2%
max_differing_permille=5

fail() {
    echo "render-test: FAIL: $*" >&2
    exit 1
}

[ -f build/package/contents/ui/EarthView.qml ] ||
    fail "build/package is missing; run tools/build.sh first"

. tools/scratch-env.sh
earthlive_scratch_env build/scratch/render

rm -rf "$render_dir"
mkdir -p "$fixture_dir" "$render_dir/eclipse-4k" "$render_dir/earth-moon-4k" "$render_dir/aurora-4k"

# Deterministic fixture maps for the assertions. Day maps: uniform mid-grey; four coloured
# quadrants (north-west red, north-east green, south-west blue, south-east yellow); and a
# red band north of 78.75° (the top 8 of 128 rows) over blue.
magick -size 64x32 xc:'#808080' -strip -define png:exclude-chunks=date,time "PNG24:$fixture_dir/grey.png"
# Moon map of the night sky: uniform mid-grey, so the Moon's lit share depends on the light alone.
magick -size 64x32 xc:'#808080' -strip -define png:exclude-chunks=date,time "PNG24:$fixture_dir/moon-grey.png"
magick -size 64x32 xc:black \
    -fill '#ff0000' -draw 'rectangle 0,0 31,15' \
    -fill '#00ff00' -draw 'rectangle 32,0 63,15' \
    -fill '#0000ff' -draw 'rectangle 0,16 31,31' \
    -fill '#ffff00' -draw 'rectangle 32,16 63,31' \
    -strip -define png:exclude-chunks=date,time "PNG24:$fixture_dir/quadrants.png"
magick -size 256x128 xc:'#0000ff' -fill '#ff0000' -draw 'rectangle 0,0 255,7' \
    -strip -define png:exclude-chunks=date,time "PNG24:$fixture_dir/polar.png"
# Night maps, in linear light as the shipped night-linear.ktx: uniform black (no city
# lights); a uniform grey #4D4D4D (77/255 = 0.302, the linear value of sRGB #959595, 0.3005)
# that passes the lights threshold, so the whole night side glows; a sparse pattern
# (4096x2048, one #FCFCFC texel at every even x and even y on black) whose average over any
# 2x2 block or larger is exactly 63 (252 / 4, so no driver rounds a mip level differently);
# and night-quarter.png, uniform #3F3F3F (63/255 = 0.247), that average. On a map decoded
# from sRGB after filtering, the pattern's minified average 63 decodes to 0.0497, below the
# lights threshold. Relief and water maps as ordinary pictures, whose water is their blue: flat
# (normal x, y at 0.5, no water) and the same flat map all water.
magick -size 64x32 xc:black -strip -define png:exclude-chunks=date,time "PNG24:$fixture_dir/night-black.png"
magick -size 64x32 xc:'#4D4D4D' -strip -define png:exclude-chunks=date,time "PNG24:$fixture_dir/night-grey.png"
magick -size 2x2 xc:black -fill '#FCFCFC' -draw 'point 0,0' -write mpr:sparse +delete \
    -size 4096x2048 tile:mpr:sparse -strip -define png:exclude-chunks=date,time "PNG24:$fixture_dir/night-sparse.png"
magick -size 64x32 xc:'#3F3F3F' -strip -define png:exclude-chunks=date,time "PNG24:$fixture_dir/night-quarter.png"
magick -size 64x32 xc:'#808000' -strip -define png:exclude-chunks=date,time "PNG24:$fixture_dir/flat.png"
magick -size 64x32 xc:'#8080ff' -strip -define png:exclude-chunks=date,time "PNG24:$fixture_dir/ocean.png"
# Cloud maps: no cover, full cover, and a white patch (texels x 2162-2207, y 1001-1046 of
# 4096x2048: longitude 10.02° to 14.06° east, latitude 2.02° south to 2.02° north) on black.
magick -size 64x32 xc:black -strip -define png:exclude-chunks=date,time "PNG24:$fixture_dir/clouds-none.png"
magick -size 64x32 xc:white -strip -define png:exclude-chunks=date,time "PNG24:$fixture_dir/clouds-full.png"
magick -size 4096x2048 xc:black -fill white -draw 'rectangle 2162,1001 2207,1046' \
    -strip -define png:exclude-chunks=date,time "PNG24:$fixture_dir/clouds-patch.png"
# Body maps (tests/render/tst_bodies.qml): a uniform mid-grey map per body, Saturn's ring strip
# opaque white, and in half/ Saturn's map with a white ring strip at alpha 128.
mkdir -p "$fixture_dir/planets/half"
for body in moon mercury venus mars jupiter saturn uranus neptune; do
    magick -size 64x32 xc:'#808080' -strip -quality 95 "$fixture_dir/planets/$body.jpg"
done
cp "$fixture_dir/planets/saturn.jpg" "$fixture_dir/planets/half/saturn.jpg"
magick -size 64x4 xc:'rgba(255,255,255,1)' -strip -define png:exclude-chunks=date,time "PNG32:$fixture_dir/planets/saturn-ring.png"
magick -size 64x4 xc:'rgba(255,255,255,0.50196)' -strip -define png:exclude-chunks=date,time \
    "PNG32:$fixture_dir/planets/half/saturn-ring.png"
# A checkerboard Jupiter map (1024×512, 8-px squares) for the band flow's assertions; the other
# files are planets/'s, so that bodyMapBase can point at the directory.
mkdir -p "$fixture_dir/planets-checker"
cp "$fixture_dir"/planets/*.jpg "$fixture_dir"/planets/saturn-ring.png "$fixture_dir/planets-checker/"
magick -size 16x16 xc:white -fill black -draw 'rectangle 0,0 7,7' -draw 'rectangle 8,8 15,15' -write mpr:checker +delete \
    -size 1024x512 tile:mpr:checker -strip -quality 95 "$fixture_dir/planets-checker/jupiter.jpg"
# The star catalogue of the assembled star table, for tests/render/tst_starfield.qml.
# A picture of the Sun's disc for EarthView.sunImage (tests/render/tst_sun.qml): 64×64, black, with a
# uniform #20C040 disc of radius 0.4 (25.6 px) at the centre (pixel centres at i + 0.5 in uv).
magick -size 64x64 xc:black -fill '#20C040' -draw 'circle 31.5,31.5 31.5,57.1' \
    -strip -define png:exclude-chunks=date,time "PNG24:$fixture_dir/sun-disc.png"
# Lossless stand-ins for NASA's SDO image (1024×1024) for the limb rule and the caption clamp
# (tests/render/tst_sun.qml): black with a disc of SDO's geometry (centre 511.5, radius 482.5 px)
# whose upper half is pure red and lower half pure green (no blue in the disc), and pure blue
# caption rows directly below the disc (995 to 1005; SDO burns its caption at x 4 to 321 there, the
# block here spans the whole width so that it also lies under the disc's lowest point); and black
# with a bright blob spanning less than 40 % of the width (no plausible disc).
magick -size 1024x1024 xc:black +antialias -fill '#FF0000' -draw 'circle 511.5,511.5 511.5,29' \
    \( -size 1024x1024 xc:black +antialias -fill '#00FF00' -draw 'circle 511.5,511.5 511.5,29' -crop 1024x512+0+512 +repage \) \
    -geometry +0+512 -composite -fill '#0000FF' -draw 'rectangle 0,995 1023,1005' \
    -strip -define png:exclude-chunks=date,time "PNG24:$fixture_dir/sdo-disc.png"
magick -size 1024x1024 xc:black +antialias -fill '#FFC040' -draw 'circle 511.5,511.5 511.5,411.5' \
    -strip -define png:exclude-chunks=date,time "PNG24:$fixture_dir/sdo-nodisc.png"

node tests/render/stars-fixture.mjs build/package/contents/textures/star-table.png \
    build/package/contents/data/sky-tables.mjs "$fixture_dir/stars.mjs"
# The constellation figures of the assembled line table, for tests/render/tst_skylabels.qml.
node tests/render/lines-fixture.mjs build/package/contents/textures/sky-lines.png \
    build/package/contents/data/sky-tables.mjs "$fixture_dir/lines.mjs"
# Milky Way maps in the shipped map's BC1 KTX form: all black (adds nothing) and a white spot
# on black, for tests/render/tst_milkyway.qml and tests/render/tst_starfield.qml.
node tests/render/milkyway-fixtures.mjs "$fixture_dir"
# Pyramids of the Earth's day map with known levels and level 0 of the assembled night map as an ordinary
# picture, for tests/render/tst_pyramid.qml and test_pole of tests/render/tst_earthview.qml.
node tests/render/pyramid-fixtures.mjs build/package/contents/textures/night-linear.ktx "$fixture_dir"
# Relief and water maps: the shipped one without water and with water everywhere, for tests/render/tst_earthview.qml,
# a river, an island and banks, for tests/render/tst_pyramid.qml and tests/render/tst_detailtiles.qml, and levels of the
# shipped small one as ordinary pictures, for tests/render/tst_detailtiles.qml.
node tests/render/water-fixtures.mjs build/package/contents/textures/relief-water.ktx \
    build/package/contents/textures/relief-water-coarse.ktx "$fixture_dir"
# Folders of detail tiles (one colour a tile, a grey, a pattern, kinds of sea, lake, brown water, land, snow and ice, a
# coast, the banks of the map above, an incomplete one and two with a tile that cannot be used) and maps to go with them,
# for tests/render/tst_detailtiles.qml.
node tests/render/detail-fixtures.mjs "$fixture_dir/detail" "$fixture_dir/banks.ktx"
# Aurora grid pictures as the assembled aurora.mjs encodes them (an empty grid and upstream's
# synthetic k = 7 oval) and their cap bounds, for tests/render/tst_aurora.qml.
node tests/render/aurora-fixtures.mjs "$fixture_dir"
# Cloud maps in the live server's form, whole and packed by the assembled cloudpack.mjs, their texels, and two
# uniform ones, for tests/render/tst_clouds.qml.
node tests/render/clouds-fixtures.mjs "$fixture_dir"
# Tables of the station's model for tests/render/tst_issmodel.qml: two overlapping triangles, the
# assembled mesh in white, and its decoded triangles.
node tests/render/issmodel-fixture.mjs build/package/contents/textures/iss-model.png \
    build/package/contents/data/iss-model.mjs "$fixture_dir"

shopt -s nullglob
test_files=(tests/render/tst_*.qml)
shopt -u nullglob
[ "${#test_files[@]}" -gt 0 ] || fail "no test files tests/render/tst_*.qml"

export QT_QPA_PLATFORM=xcb
export QSG_RHI_BACKEND=opengl
# tests/render/tst_clouds.qml reads its fixtures' bytes with XMLHttpRequest.
export QML_XHR_ALLOW_FILE_READ=1

# One Xvfb display of 3840×3840 for the renderer probe and every test file. --auto-display lets
# the X server bind the first free display itself (Xvfb -displayfd), so
# concurrent runs from several worktrees each get their own display; with a
# failed server start xvfb-run reports DISPLAY ":" without a number. Xvfb's
# output goes through a pipe into $xvfb_log because xvfb-run truncates its error
# file on exit; the log holds harmless xkbcomp keysym warnings and is shown only
# on failure.
status=0
xvfb-run --auto-display --server-args="-screen 0 3840x3840x24" --error-file=>(cat >"$xvfb_log") bash -c '
    if [ "$DISPLAY" = ":" ]; then
        echo "render-test: xvfb-run did not report a display number" >&2
        exit 1
    fi
    echo "render-test: display $DISPLAY"
    glxinfo -B | grep -E "OpenGL (renderer|version) string"
    status=0
    for file in "$@"; do
        qmltestrunner -input "$file" || status=$?
    done
    exit "$status"
' render "${test_files[@]}" >"$log" 2>&1 || status=$?
# Let the log pipe drain; it closes once Xvfb has exited.
wait "$!" || true
cat "$log"
if [ "$status" -ne 0 ]; then
    if [ -s "$xvfb_log" ]; then
        echo "render-test: Xvfb log:" >&2
        cat "$xvfb_log" >&2
    fi
    fail "the headless render run exited with status $status"
fi

renderer=$(grep -m1 "OpenGL renderer string" "$log" || true)
case "$renderer" in
    *llvmpipe*) echo "render-test: renderer: ${renderer#*: }" ;;
    *) fail "the Xvfb display does not use Mesa llvmpipe (${renderer:-no renderer reported})" ;;
esac

shopt -s nullglob
grabs=("$render_dir"/*.png)
references=("$reference_dir"/*.png)
shopt -u nullglob
[ "${#grabs[@]}" -gt 0 ] || fail "the test wrote no grabs to $render_dir"

if [ "$update" -eq 1 ]; then
    mkdir -p "$reference_dir"
    rm -f "${references[@]}"
    for grab in "${grabs[@]}"; do
        cp "$grab" "$reference_dir/"
    done
    echo "render-test: ${#grabs[@]} reference images updated in $reference_dir"
    references=("$reference_dir"/*.png)
fi

failed=0
for reference in "${references[@]}"; do
    [ -f "$render_dir/$(basename "$reference")" ] || {
        echo "render-test: no grab for reference $reference" >&2
        failed=1
    }
done

for grab in "${grabs[@]}"; do
    name=$(basename "$grab" .png)
    reference="$reference_dir/$name.png"
    diff_image="$render_dir/$name.diff.png"
    if [ ! -f "$reference" ]; then
        echo "render-test: no reference image for $grab" >&2
        failed=1
        continue
    fi
    ref_size=$(magick identify -format "%wx%h" "$reference")
    grab_size=$(magick identify -format "%wx%h" "$grab")
    if [ "$ref_size" != "$grab_size" ]; then
        echo "render-test: $name: size mismatch: grab $grab_size, reference $ref_size" >&2
        failed=1
        continue
    fi
    # Per-pixel mask of differences above the channel tolerance (white = differs).
    magick "$reference" "$grab" -compose difference -composite -alpha off \
        -separate -evaluate-sequence max -threshold "$channel_tolerance" "$diff_image"
    read -r differing total < <(magick "$diff_image" -format "%[fx:round(mean*w*h)] %[fx:w*h]\n" info:)
    allowed=$((total * max_differing_permille / 1000))
    if [ "$differing" -gt "$allowed" ]; then
        echo "render-test: $name: $differing of $total pixels differ by more than $channel_tolerance (allowed: $allowed); difference mask: $diff_image" >&2
        failed=1
    else
        echo "render-test: $name: $differing of $total pixels differ by more than $channel_tolerance (allowed: $allowed)"
        rm -f "$diff_image"
    fi
done

[ "$failed" -eq 0 ] || fail "rendered frames differ from the references in $reference_dir"
echo "render-test: PASS (${#grabs[@]} images)"
