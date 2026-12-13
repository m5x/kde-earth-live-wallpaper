#!/usr/bin/env bash
# Headless pacing tests: runs tests/pacing/ (qmltestrunner) against the assembled
# EarthView (build/package, see tools/build.sh) in the render tests' environment: the
# xcb platform plugin on an Xvfb display, the OpenGL RHI and Mesa llvmpipe. The tests
# count frames the scene graph actually swapped, so the offscreen platform (which falls
# back to Qt Quick's software backend) is not used. Fails on a failing, erroring or
# skipped test and on a test file that does not load. Writes its logs and fixtures to
# build/pacing/ and the info-line screenshots to build/screenshots/. The time zone is UTC,
# so the info line's date and time at a fixed instant are the same on every host. The X server picks its own free display, so runs in several worktrees
# at the same time do not share or stop each other's display.
#
# Usage: tools/pacing-test.sh
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

test_dir=tests/pacing
out_dir=build/pacing
log="$out_dir/pacing.log"
xvfb_log="$out_dir/xvfb.log"

fail() {
    echo "pacing-test: FAIL: $*" >&2
    exit 1
}

[ -f build/package/contents/ui/EarthView.qml ] ||
    fail "build/package is missing; run tools/build.sh first"
[ -f "${EARTHLIVE_KI18N_QML_LIBRARY:-}" ] ||
    fail "EARTHLIVE_KI18N_QML_LIBRARY does not name KI18n's QML library; run in the dev shell"

. tools/scratch-env.sh
earthlive_scratch_env build/scratch/pacing

rm -rf "$out_dir" build/screenshots/wallpaper-*.png
mkdir -p "$out_dir/fixtures" build/screenshots

# Fixtures for the lit/dark checks and the texture-load redraw (the render tests' maps):
# a uniform mid-grey day map, a black night map (no city lights) and a flat
# normal-specular map without ocean; night-swap.png (black) is loaded only by the
# texture-load redraw test, so it is never in Qt's pixmap cache when that test swaps it in.
magick -size 64x32 xc:'#808080' -strip -define png:exclude-chunks=date,time "PNG24:$out_dir/fixtures/grey.png"
magick -size 64x32 xc:black -strip -define png:exclude-chunks=date,time "PNG24:$out_dir/fixtures/night-black.png"
magick -size 64x32 xc:'#808000' -strip -define png:exclude-chunks=date,time "PNG24:$out_dir/fixtures/flat.png"
magick -size 64x32 xc:black -strip -define png:exclude-chunks=date,time "PNG24:$out_dir/fixtures/night-swap.png"

# LANG alone decides the locale (the gate environment sets C.UTF-8), so the info line's date and
# numbers are the same whatever LC_* variables the caller's session sets.
unset LC_ALL LC_CTYPE LC_NUMERIC LC_TIME LC_COLLATE LC_MONETARY LC_MESSAGES LC_PAPER LC_NAME LC_ADDRESS \
    LC_TELEPHONE LC_MEASUREMENT LC_IDENTIFICATION
export TZ=UTC
export QT_QPA_PLATFORM=xcb
export QSG_RHI_BACKEND=opengl
# Logs the scene graph setup (render loop, graphics API) at the start of the run.
export QSG_INFO=1

# One Xvfb display for both the renderer probe and the tests. --auto-display lets
# the X server bind the first free display itself (Xvfb -displayfd), so concurrent
# runs from several worktrees each get their own display; with a failed server
# start xvfb-run reports DISPLAY ":" without a number. Xvfb's output goes through a
# pipe into $xvfb_log because xvfb-run truncates its error file on exit; the log
# holds harmless xkbcomp keysym warnings and is shown only on failure.
status=0
xvfb-run --auto-display --error-file=>(cat >"$xvfb_log") bash -c '
    if [ "$DISPLAY" = ":" ]; then
        echo "pacing-test: xvfb-run did not report a display number" >&2
        exit 1
    fi
    echo "pacing-test: display $DISPLAY"
    glxinfo -B | grep -E "OpenGL (renderer|version) string"
    # KI18n'"'"'s QML library is preloaded, so it starts on the main thread as in the Plasma
    # hosts, which link it; loaded lazily by the QML type loader it warns about its event filter.
    LD_PRELOAD="$EARTHLIVE_KI18N_QML_LIBRARY" qmltestrunner -input "$1"
' pacing "$test_dir" >"$log" 2>&1 || status=$?
# Let the log pipe drain; it closes once Xvfb has exited.
wait "$!" || true
cat "$log"
if [ "$status" -ne 0 ]; then
    if [ -s "$xvfb_log" ]; then
        echo "pacing-test: Xvfb log:" >&2
        cat "$xvfb_log" >&2
    fi
    fail "the headless test run exited with status $status"
fi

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
