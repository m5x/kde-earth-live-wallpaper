#!/usr/bin/env bash
# Headless render tests: renders the assembled EarthView (build/package, see
# tools/build.sh) under Mesa llvmpipe on Xvfb with the xcb platform plugin and the
# OpenGL RHI. tests/render/tst_earthview.qml asserts rendered pixels and saves one grab
# per reference case and orientation as build/render/<case>-<orientation>.png; this
# script then compares every grab with tests/render/reference/<case>-<orientation>.png.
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

test_file=tests/render/tst_earthview.qml
reference_dir=tests/render/reference
render_dir=build/render
fixture_dir="$render_dir/fixtures"
log="$render_dir/render.log"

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
mkdir -p "$fixture_dir"

# Deterministic fixture day maps for the assertions: uniform mid-grey; four coloured
# quadrants (north-west red, north-east green, south-west blue, south-east yellow); and a
# red band north of 78.75° (the top 8 of 128 rows) over blue.
magick -size 64x32 xc:'#808080' -strip -define png:exclude-chunks=date,time "PNG24:$fixture_dir/grey.png"
magick -size 64x32 xc:black \
    -fill '#ff0000' -draw 'rectangle 0,0 31,15' \
    -fill '#00ff00' -draw 'rectangle 32,0 63,15' \
    -fill '#0000ff' -draw 'rectangle 0,16 31,31' \
    -fill '#ffff00' -draw 'rectangle 32,16 63,31' \
    -strip -define png:exclude-chunks=date,time "PNG24:$fixture_dir/quadrants.png"
magick -size 256x128 xc:'#0000ff' -fill '#ff0000' -draw 'rectangle 0,0 255,7' \
    -strip -define png:exclude-chunks=date,time "PNG24:$fixture_dir/polar.png"

export QT_QPA_PLATFORM=xcb
export QSG_RHI_BACKEND=opengl

# One Xvfb display for both the renderer probe and the test.
status=0
xvfb-run -a bash -c '
    glxinfo -B | grep -E "OpenGL (renderer|version) string"
    qmltestrunner -input "$1"
' render "$test_file" >"$log" 2>&1 || status=$?
cat "$log"
[ "$status" -eq 0 ] || fail "qmltestrunner exited with status $status"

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
