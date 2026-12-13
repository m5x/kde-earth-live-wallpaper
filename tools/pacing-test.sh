#!/usr/bin/env bash
# Headless pacing tests: runs tests/pacing/ (qmltestrunner) against the assembled
# EarthView (build/package, see tools/build.sh) in the render tests' environment: the
# xcb platform plugin on an Xvfb display, the OpenGL RHI and Mesa llvmpipe. The tests
# count frames the scene graph actually swapped, so the offscreen platform (which falls
# back to Qt Quick's software backend) is not used. Fails on a failing, erroring or
# skipped test and on a test file that does not load. Writes its log and fixture to
# build/pacing/.
#
# Usage: tools/pacing-test.sh
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

test_dir=tests/pacing
out_dir=build/pacing
log="$out_dir/pacing.log"

fail() {
    echo "pacing-test: FAIL: $*" >&2
    exit 1
}

[ -f build/package/contents/ui/EarthView.qml ] ||
    fail "build/package is missing; run tools/build.sh first"

. tools/scratch-env.sh
earthlive_scratch_env build/scratch/pacing

rm -rf "$out_dir"
mkdir -p "$out_dir/fixtures"

# Uniform mid-grey day map for the lit/dark checks (the render tests' grey.png).
magick -size 64x32 xc:'#808080' -strip -define png:exclude-chunks=date,time "PNG24:$out_dir/fixtures/grey.png"

export QT_QPA_PLATFORM=xcb
export QSG_RHI_BACKEND=opengl
# Logs the scene graph setup (render loop, graphics API) at the start of the run.
export QSG_INFO=1

status=0
xvfb-run -a bash -c '
    glxinfo -B | grep -E "OpenGL (renderer|version) string"
    qmltestrunner -input "$1"
' pacing "$test_dir" >"$log" 2>&1 || status=$?
cat "$log"
[ "$status" -eq 0 ] || fail "qmltestrunner exited with status $status"

renderer=$(grep -m1 "OpenGL renderer string" "$log" || true)
case "$renderer" in
    *llvmpipe*) echo "pacing-test: renderer: ${renderer#*: }" ;;
    *) fail "the Xvfb display does not use Mesa llvmpipe (${renderer:-no renderer reported})" ;;
esac

totals=$(grep "^Totals:" "$log" || true)
[ -n "$totals" ] || fail "qmltestrunner reported no totals"
while read -r line; do
    skipped=$(sed -E 's/.* ([0-9]+) skipped.*/\1/' <<<"$line")
    [ "$skipped" = 0 ] || fail "skipped tests: $line"
done <<<"$totals"
echo "pacing-test: PASS"
