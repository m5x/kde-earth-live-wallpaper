#!/usr/bin/env bash
# Headless render test: renders the assembled EarthView (build/package, see
# tools/build.sh) under Mesa llvmpipe on Xvfb with the xcb platform plugin and the
# OpenGL RHI, then compares the grabbed frame with the committed reference image.
#
# Usage: tools/render-test.sh [--update-reference]
#   --update-reference  copy the fresh grab over the reference image (inspect it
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
reference=tests/render/reference/earthview-gradient.png
render_dir=build/render
grab="$render_dir/earthview-gradient.png"
diff_image="$render_dir/earthview-gradient.diff.png"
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
mkdir -p "$render_dir"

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

[ -f "$grab" ] || fail "the test did not write $grab"

if [ "$update" -eq 1 ]; then
    cp "$grab" "$reference"
    echo "render-test: reference updated: $reference"
    magick "$reference" -format \
        "render-test: corners (0,0)=%[pixel:p{0,0}] (w-1,0)=%[pixel:p{w-1,0}] (0,h-1)=%[pixel:p{0,h-1}] (w-1,h-1)=%[pixel:p{w-1,h-1}]\n" info:
fi

[ -f "$reference" ] || fail "reference image $reference is missing"

ref_size=$(magick identify -format "%wx%h" "$reference")
grab_size=$(magick identify -format "%wx%h" "$grab")
[ "$ref_size" = "$grab_size" ] ||
    fail "size mismatch: grab $grab_size, reference $ref_size"

# Per-pixel mask of differences above the channel tolerance (white = differs).
magick "$reference" "$grab" -compose difference -composite -alpha off \
    -separate -evaluate-sequence max -threshold "$channel_tolerance" "$diff_image"
read -r differing total < <(magick "$diff_image" -format "%[fx:round(mean*w*h)] %[fx:w*h]\n" info:)
allowed=$((total * max_differing_permille / 1000))

echo "render-test: $differing of $total pixels differ by more than $channel_tolerance (allowed: $allowed)"
if [ "$differing" -gt "$allowed" ]; then
    fail "the rendered frame differs from $reference; difference mask: $diff_image"
fi
rm -f "$diff_image"
echo "render-test: PASS"
