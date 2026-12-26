#!/usr/bin/env bash
# Headless live-cloud, live Sun image, aurora and ISS orbit tests: runs tests/clouds/ (qmltestrunner:
# tst_liveclouds.qml, tst_sunimage.qml, tst_aurora.qml, tst_iss.qml, tst_issstore.qml, the file that keeps the ISS's
# orbit between two starts, and with the assembled
# WallpaperView tst_cloudswallpaper.qml, the FineClouds entry on, off, changed and paused,
# tst_aurorawallpaper.qml, the Auroras entry on, off, with another body and paused, and
# tst_isswallpaper.qml, the same for the Iss entry and the ISS views)
# against the assembled EarthView (build/package, see tools/build.sh) and a loopback HTTP server (tests/clouds/server.mjs, bound
# to 127.0.0.1 only) that stands in for the live cloud server, for NASA's SDO image server,
# for NOAA's OVATION aurora forecast and for CelesTrak's elements of the ISS; no request goes to any other host. The tests move the
# views' clocks by hand. The aurora fixtures (two OVATION files, a truncated one, three local grid
# pictures and their expected facts) are written by tests/clouds/aurora-fixtures.mjs. The files that
# tst_issstore.qml stores the orbit in are in build/clouds/iss-store/, where this script puts the damaged
# and the unwritable ones; the test reads their bytes with XMLHttpRequest (QML_XHR_ALLOW_FILE_READ=1) and writes one
# with it in the place of another process (QML_XHR_ALLOW_FILE_WRITE=1), because the Settings objects of one process
# share what Qt holds of a file.
# Environment as the render and pacing tests: the xcb platform plugin on an Xvfb display,
# the OpenGL RHI and Mesa llvmpipe. Fails on a failing, erroring or skipped test, on a test
# file that does not load, and when a HEAD request for a cloud map reached the server.
# Writes its logs and fixtures to build/clouds/.
#
# Usage: tools/clouds-test.sh
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

test_dir=tests/clouds
out_dir=build/clouds
fixture_dir="$out_dir/fixtures"
log="$out_dir/clouds.log"
server_log="$out_dir/server.log"
xvfb_log="$out_dir/xvfb.log"

fail() {
    echo "clouds-test: FAIL: $*" >&2
    exit 1
}

[ -f build/package/contents/ui/EarthView.qml ] ||
    fail "build/package is missing; run tools/build.sh first"

[ -f "${EARTHLIVE_KI18N_QML_LIBRARY:-}" ] ||
    fail "EARTHLIVE_KI18N_QML_LIBRARY does not name KI18n's QML library; run in the dev shell"

. tools/scratch-env.sh
earthlive_scratch_env build/scratch/clouds

rm -rf "$out_dir"
mkdir -p "$fixture_dir"

# The cloud maps the server sends (tests/clouds/cloud-fixtures.mjs), and the render tests' grey
# day map, black night map and flat relief and water map.
node tests/clouds/cloud-fixtures.mjs "$fixture_dir"
magick -size 64x32 xc:'#808080' -strip -define png:exclude-chunks=date,time "PNG24:$fixture_dir/grey.png"
magick -size 64x32 xc:black -strip -define png:exclude-chunks=date,time "PNG24:$fixture_dir/night-black.png"
magick -size 64x32 xc:'#808000' -strip -define png:exclude-chunks=date,time "PNG24:$fixture_dir/flat.png"

# Stand-ins for SDO's 1024x1024 image of the Sun: a disc of SDO's geometry (centre 511.5, radius
# 482.5 px: x 29 to 994 on the middle row) with its upper and lower half in two colours, and a
# pure blue caption block in the rows below the disc (SDO burns its caption there); a second image
# in other colours; and an image whose bright blob spans less than 40 % of the width (no disc).
sun_disc() { # <upper colour> <lower colour> <output>
    magick -size 1024x1024 xc:black -fill "$1" -draw 'circle 511.5,511.5 511.5,29' \
        \( -size 1024x1024 xc:black -fill "$2" -draw 'circle 511.5,511.5 511.5,29' -crop 1024x512+0+512 +repage \) \
        -geometry +0+512 -composite -fill '#0000FF' -draw 'rectangle 4,995 321,1005' -strip -quality 90 "$3"
}
sun_disc '#F0A040' '#D07020' "$fixture_dir/sun1.jpg"
sun_disc '#80F040' '#40C080' "$fixture_dir/sun2.jpg"
magick -size 1024x1024 xc:black -fill '#F0A040' -draw 'circle 511.5,511.5 511.5,411.5' -strip -quality 90 "$fixture_dir/nodisc.jpg"

# NOAA's OVATION stand-ins, the local grid pictures and their expected facts (aurora.mjs).
node tests/clouds/aurora-fixtures.mjs "$fixture_dir"

# What tests/clouds/tst_issstore.qml finds in place of a stored orbit: an empty file, one cut short, bytes that are no
# text (none is "[", which begins a section), a section header without its end, a file that cannot be written and a
# folder in which none can. The folder stays empty, so that rm -rf can remove it.
store_dir="$out_dir/iss-store"
mkdir -p "$store_dir/read-only"
: >"$store_dir/empty.ini"
printf '[General]\nrecord="{\\"v\\":1,\\"url\\":\\"http://127.0.0.1' >"$store_dir/truncated.ini"
node -e 'const b = Buffer.alloc(512).map((_, i) => (i * i * 73 + i * 41 + 17) % 251);
    process.stdout.write(b.map(x => x === 0x5b ? 0 : x))' >"$store_dir/random.ini"
printf '[Gen\nrecord=1\n' >"$store_dir/broken-header.ini"
printf '[General]\nrecord=none\n' >"$store_dir/read-only.ini"
chmod 444 "$store_dir/read-only.ini"
chmod 555 "$store_dir/read-only"

# No proxy: the loopback server is reached directly.
unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY all_proxy ALL_PROXY
export no_proxy=127.0.0.1 NO_PROXY=127.0.0.1

server_pid=
stop_server() {
    if [ -n "$server_pid" ]; then
        kill "$server_pid" 2>/dev/null || true
        wait "$server_pid" 2>/dev/null || true
        server_pid=
    fi
}
trap stop_server EXIT INT TERM

# The background process may create its log only after the first read of it below.
: >"$server_log"
node tests/clouds/server.mjs "$fixture_dir" >"$server_log" 2>&1 &
server_pid=$!
port=
for _ in $(seq 100); do
    port=$(sed -nE 's/^listening ([0-9]+)$/\1/p' "$server_log" | head -n1)
    [ -n "$port" ] && break
    kill -0 "$server_pid" 2>/dev/null || break
    sleep 0.1
done
[ -n "$port" ] || { cat "$server_log" >&2; fail "the loopback server did not start"; }
echo "clouds-test: loopback server on 127.0.0.1:$port"
printf '// Generated by tools/clouds-test.sh.\nexport const BASE = "http://127.0.0.1:%s";\n' "$port" >"$out_dir/server.mjs"

export QT_QPA_PLATFORM=xcb
export QSG_RHI_BACKEND=opengl
export QML_XHR_ALLOW_FILE_READ=1
export QML_XHR_ALLOW_FILE_WRITE=1

# One Xvfb display for the renderer probe and the tests (see tools/pacing-test.sh).
status=0
xvfb-run --auto-display --error-file=>(cat >"$xvfb_log") bash -c '
    if [ "$DISPLAY" = ":" ]; then
        echo "clouds-test: xvfb-run did not report a display number" >&2
        exit 1
    fi
    echo "clouds-test: display $DISPLAY"
    glxinfo -B | grep -E "OpenGL (renderer|version) string"
    # KI18n'"'"'s QML library is preloaded, so it starts on the main thread as in the Plasma
    # hosts, which link it; loaded lazily by the QML type loader it warns about its event filter
    # (the label of the space station'"'"'s marker is a message).
    LD_PRELOAD="$EARTHLIVE_KI18N_QML_LIBRARY" qmltestrunner -input "$1"
' clouds "$test_dir" >"$log" 2>&1 || status=$?
# Let the log pipe drain; it closes once Xvfb has exited.
wait "$!" || true
stop_server
cat "$log"
if [ "$status" -ne 0 ]; then
    if [ -s "$xvfb_log" ]; then
        echo "clouds-test: Xvfb log:" >&2
        cat "$xvfb_log" >&2
    fi
    echo "clouds-test: server log:" >&2
    cat "$server_log" >&2
    fail "the headless test run exited with status $status"
fi

renderer=$(grep -m1 "OpenGL renderer string" "$log" || true)
case "$renderer" in
    *llvmpipe*) echo "clouds-test: renderer: ${renderer#*: }" ;;
    *) fail "the Xvfb display does not use Mesa llvmpipe (${renderer:-no renderer reported})" ;;
esac

totals=$(grep "^Totals:" "$log" || true)
[ -n "$totals" ] || fail "qmltestrunner reported no totals"
while read -r line; do
    skipped=$(sed -E 's/.* ([0-9]+) skipped.*/\1/' <<<"$line")
    [ "$skipped" = 0 ] || fail "skipped tests: $line"
done <<<"$totals"

# The live clouds' policy: conditional GETs only.
if grep -E '^HEAD /[A-Za-z0-9_-]+/images/' "$server_log"; then
    fail "a HEAD request for a cloud map reached the server"
fi
requests=$(grep -cE '^GET /[A-Za-z0-9_-]+/images/' "$server_log" || true)
echo "clouds-test: $requests map requests reached the loopback server"
sun_requests=$(grep -cE '^(HEAD|GET) /[A-Za-z0-9_-]+/assets/img/latest/' "$server_log" || true)
echo "clouds-test: $sun_requests Sun image requests reached the loopback server"
aurora_requests=$(grep -cE '^(HEAD|GET) /[A-Za-z0-9_-]+/json/ovation_aurora_latest\.json' "$server_log" || true)
echo "clouds-test: $aurora_requests aurora requests reached the loopback server"
iss_requests=$(grep -cE '^(HEAD|GET) /[A-Za-z0-9_-]+/NORAD/elements/gp\.php' "$server_log" || true)
echo "clouds-test: $iss_requests ISS orbit requests reached the loopback server"
echo "clouds-test: PASS"
