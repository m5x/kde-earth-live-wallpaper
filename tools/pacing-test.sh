#!/usr/bin/env bash
# Headless pacing tests: runs the test files tests/pacing/tst_*.qml (qmltestrunner) against the
# assembled EarthView (build/package, see tools/build.sh) in the render tests' environment: the
# xcb platform plugin on an Xvfb display, the OpenGL RHI and Mesa llvmpipe. The tests count
# frames the scene graph actually swapped, so the offscreen platform (which falls back to Qt
# Quick's software backend) is not used. The time zone is UTC, so the info line's date and time
# at a fixed instant are the same on every host.
#
# Each test file runs concurrently with the others in its own qmltestrunner on its own Xvfb
# display, with its own scratch HOME and XDG directories (build/scratch/pacing-<file>). The X
# server picks its own free display, so neither the files of one run nor runs in several
# worktrees at the same time share or stop each other's display. Once every file has finished,
# the script prints each file's log in file order and checks it: the run exited with status 0,
# the display used Mesa llvmpipe, qmltestrunner reported its totals, and no test was skipped.
# A failing or erroring test and a test file that does not load make the run exit non-zero.
# The script fails, naming every failing file, if any file fails a check.
#
# Writes each file's log to build/pacing/<file>.log and its Xvfb output to
# build/pacing/<file>-xvfb.log (shown on failure), the fixtures to build/pacing/fixtures/ (among them
# the aurora grids and OVATION files in build/pacing/fixtures/aurora/) and the info-line screenshots
# to build/screenshots/.
#
# When tests/pacing/tst_aurora.qml, tests/pacing/tst_detailtiles.qml or tests/pacing/tst_iss.qml runs, the
# script also starts the loopback server tests/clouds/server.mjs (bound to 127.0.0.1 only, serving
# build/pacing/fixtures/aurora/, which also holds the live-cloud stand-in map1.jpg; the proxy variables
# unset), writes its address to build/pacing/server.mjs and its log to build/pacing/server.log, stops
# it on exit, prints how many aurora, cloud-map and orbit requests reached it, and fails when a request
# target with a URL fragment reached it. A run without these files starts no server.
#
# Usage: tools/pacing-test.sh [tests/pacing/tst_<name>.qml ...]
#   With no arguments every tests/pacing/tst_*.qml file runs; otherwise only the named files.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

test_dir=tests/pacing
out_dir=build/pacing

fail() {
    echo "pacing-test: FAIL: $*" >&2
    exit 1
}

usage() {
    echo "usage: tools/pacing-test.sh [$test_dir/tst_<name>.qml ...]" >&2
    exit 2
}

files=()
if [ "$#" -eq 0 ]; then
    shopt -s nullglob
    files=("$test_dir"/tst_*.qml)
    shopt -u nullglob
    [ "${#files[@]}" -gt 0 ] || fail "no test files $test_dir/tst_*.qml"
else
    for arg in "$@"; do
        file=${arg#./}
        name=${file#"$test_dir"/}
        if [ "$name" = "$file" ] || [[ "$name" != tst_*.qml || "$name" == */* ]]; then
            echo "pacing-test: $arg is not a $test_dir/tst_*.qml file" >&2
            usage
        fi
        [ -f "$file" ] || {
            echo "pacing-test: $arg does not exist" >&2
            usage
        }
        files+=("$file")
    done
fi

[ -f build/package/contents/ui/EarthView.qml ] ||
    fail "build/package is missing; run tools/build.sh first"
[ -f "${EARTHLIVE_KI18N_QML_LIBRARY:-}" ] ||
    fail "EARTHLIVE_KI18N_QML_LIBRARY does not name KI18n's QML library; run in the dev shell"

. tools/scratch-env.sh

rm -rf "$out_dir" build/screenshots/wallpaper-*.png
mkdir -p "$out_dir/fixtures" build/screenshots

# Fixtures for the lit/dark checks and the texture-load redraw (the render tests' maps):
# a uniform mid-grey day map, a black night map (no city lights) and a flat
# normal-specular map without ocean. night-swap.png (black) and copies of the shipped day and night
# maps are each loaded by one row of tests/pacing/tst_pacing.qml only (the *-swap files by the
# texture-load redraw test, the *-pause files by the test that pauses during the load), so none is in
# Qt's pixmap cache when its row requests it.
magick -size 64x32 xc:'#808080' -strip -define png:exclude-chunks=date,time "PNG24:$out_dir/fixtures/grey.png"
magick -size 64x32 xc:black -strip -define png:exclude-chunks=date,time "PNG24:$out_dir/fixtures/night-black.png"
magick -size 64x32 xc:'#808000' -strip -define png:exclude-chunks=date,time "PNG24:$out_dir/fixtures/flat.png"
magick -size 64x32 xc:black -strip -define png:exclude-chunks=date,time "PNG24:$out_dir/fixtures/night-swap.png"
for n in swap pause; do
    cp build/package/contents/textures/day.ktx "$out_dir/fixtures/day-$n.ktx"
    cp build/package/contents/textures/night-linear.ktx "$out_dir/fixtures/night-$n.ktx"
done
# Milky Way maps for tests/pacing/tst_milkyway.qml: a copy of the shipped map that only the
# paused-load test loads, so it is never in Qt's pixmap cache when that test requests it, and a
# truncated map (the shipped map's first 100 bytes: the KTX header without its image data).
cp build/package/contents/textures/milkyway.ktx "$out_dir/fixtures/milkyway-pause.ktx"
head -c 100 build/package/contents/textures/milkyway.ktx >"$out_dir/fixtures/milkyway-truncated.ktx"
# Moon maps for tests/pacing/tst_skybodies.qml: copies of the shipped map, each loaded by one test
# only, so none is in Qt's pixmap cache when its test requests it (moon-missing.jpg is not written).
for n in 0 1 2 3; do
    cp build/package/contents/textures/moon-sky.jpg "$out_dir/fixtures/moon-load-$n.jpg"
done
# Moon maps for tests/pacing/tst_earthmoon.qml: moon-view-rate.jpg for the cases that do not count
# the map's load, and copies each loaded by one case only (moon-view-missing.jpg is not written).
cp build/package/contents/textures/moon-sky.jpg "$out_dir/fixtures/moon-view-rate.jpg"
for n in 0 1 2 3 4 5 6 7 8 9 10 11; do
    cp build/package/contents/textures/moon-sky.jpg "$out_dir/fixtures/moon-view-$n.jpg"
done

# Pictures of the Sun's disc for tests/pacing/tst_sun.qml (EarthView.sunImage): 64×64, black, with a
# disc of radius 0.4 in one colour each; each loaded by one case only (sun-picture-<n>.png), so none
# is in Qt's pixmap cache when its case requests it.
for n in 0 1 2 3 4 5; do
    magick -size 64x64 xc:black -fill "rgb($((200 - 20 * n)),$((120 + 20 * n)),40)" -draw 'circle 31.5,31.5 31.5,57.1' \
        -strip -define png:exclude-chunks=date,time "PNG24:$out_dir/fixtures/sun-picture-$n.png"
done

# Aurora grids for tests/pacing/tst_aurora.qml (EarthView.auroraGridImage) in fixtures/aurora/: the
# loopback tests' OVATION files, grid pictures and expected facts (tests/clouds/aurora-fixtures.mjs:
# ovation1.json, ovation2.json, grid-a.bmp, grid-b.bmp, grid-empty.bmp, aurora-fixtures.mjs), and
# in fixtures/aurora/strong/ the render tests' strong synthetic oval (tests/render/aurora-fixtures.mjs:
# aurora-k7.bmp and its cap bound). aurora-strong.bmp, a copy of the strong grid, is shared by the
# rate cases, which do not count its load; each aurora-grid-<n>.bmp is loaded by one case only, so
# none is in Qt's pixmap cache when its case requests it:
#   0 strong (test_pausedWithGrid); 1 grid-a, 2 grid-b (test_pictureDuringPause);
#   3 strong, 4 grid-b, 5 grid-empty, 6 strong (test_oneUpdatePerCommittedFile).
aurora_dir="$out_dir/fixtures/aurora"
node tests/clouds/aurora-fixtures.mjs "$aurora_dir"
node tests/render/aurora-fixtures.mjs "$aurora_dir/strong"
cp "$aurora_dir/strong/aurora-k7.bmp" "$aurora_dir/aurora-strong.bmp"
aurora_copies=(strong/aurora-k7.bmp grid-a.bmp grid-b.bmp strong/aurora-k7.bmp grid-b.bmp grid-empty.bmp strong/aurora-k7.bmp)
for n in "${!aurora_copies[@]}"; do
    cp "$aurora_dir/${aurora_copies[$n]}" "$aurora_dir/aurora-grid-$n.bmp"
done

# The live-cloud stand-in of tools/clouds-test.sh, served to tests/pacing/tst_iss.qml.
magick -size 64x32 gradient:white-black -colorspace Gray -strip -quality 90 "$aurora_dir/map1.jpg"

# Folders of detail tiles for tests/pacing/tst_detailtiles.qml in fixtures/detail/ (the render tests'
# generated ones), and a copy of one in the loopback server's directory, which one case has it delete.
node tests/render/detail-fixtures.mjs "$out_dir/fixtures/detail"
cp -r "$out_dir/fixtures/detail/grey" "$aurora_dir/detail-removed"
# Copies of two of them in fixtures/detail-paths/<name>/, whose names have characters that mean something in a URL:
# "#" and "?", which begin its fragment and its query; "%" before two hexadecimal digits, which is an escape ("%41"
# is "A", "%ce" a byte that is no letter, "%23" a "#"); "%" before anything else; a space and letters that a URL
# encodes; all of them; and "#" with an empty folder next to it whose name is the part before it.
detail_paths=('plain' 'hash#x' 'query?x' 'esc%41x' 'per%cent' 'enc%23x' '100% x' 'a b' 'žluť' 'all #?% ž' 'taken#x')
for name in "${detail_paths[@]}"; do
    mkdir -p "$out_dir/fixtures/detail-paths/$name"
    cp -r "$out_dir/fixtures/detail/grey" "$out_dir/fixtures/detail/incomplete" "$out_dir/fixtures/detail-paths/$name/"
done
mkdir "$out_dir/fixtures/detail-paths/taken"

# Map sets for tests/pacing/tst_bodies.qml (the body maps of set-0 also for tst_iss.qml): set-<n>/ holds the Earth's fixture maps, a grey cloud
# map, a grey map per body and Saturn's white ring strip; each set is loaded by one case only, so
# none of its maps is in Qt's pixmap cache when that case requests it.
for n in 0 1 2 3 4 5 6 7 8 9; do
    set_dir="$out_dir/fixtures/set-$n"
    mkdir -p "$set_dir/planets"
    cp "$out_dir/fixtures/grey.png" "$out_dir/fixtures/night-black.png" "$out_dir/fixtures/flat.png" "$set_dir/"
    cp "$out_dir/fixtures/grey.png" "$set_dir/clouds.png"
    for body in moon mercury venus mars jupiter saturn uranus neptune; do
        magick -size 64x32 xc:'#808080' -strip -quality 95 "$set_dir/planets/$body.jpg"
    done
    magick -size 64x4 xc:'rgba(255,255,255,1)' -strip -define png:exclude-chunks=date,time \
        "PNG32:$set_dir/planets/saturn-ring.png"
done

# LANG alone decides the locale (the gate environment sets C.UTF-8), so the info line's date and
# numbers are the same whatever LC_* variables the caller's session sets.
unset LC_ALL LC_CTYPE LC_NUMERIC LC_TIME LC_COLLATE LC_MONETARY LC_MESSAGES LC_PAPER LC_NAME LC_ADDRESS \
    LC_TELEPHONE LC_MEASUREMENT LC_IDENTIFICATION
export TZ=UTC
export QT_QPA_PLATFORM=xcb
export QSG_RHI_BACKEND=opengl
# Logs the scene graph setup (render loop, graphics API) at the start of the run.
export QSG_INFO=1
# tests/pacing/tst_isspathcost.qml and tests/pacing/tst_globecost.qml read their process's CPU time from
# /proc/self/stat with XMLHttpRequest.
export QML_XHR_ALLOW_FILE_READ=1

# The loopback server for tests/pacing/tst_aurora.qml (tests/clouds/server.mjs, bound to 127.0.0.1
# only, serving the aurora fixtures; the stale forecast's removal needs a grid fetched through the
# agent), tests/pacing/tst_iss.qml (the orbit's requests and the live cloud map) and
# tests/pacing/tst_detailtiles.qml (a folder removed while in use), started only when one of them runs. Its address goes to build/pacing/server.mjs, its log
# (every request line received) to build/pacing/server.log. It is stopped on exit, also on failure
# and interrupt.
server_pid=
server_log="$out_dir/server.log"
main_pid=$BASHPID
stop_server() {
    if [ "$BASHPID" = "$main_pid" ] && [ -n "$server_pid" ]; then
        kill "$server_pid" 2>/dev/null || true
        wait "$server_pid" 2>/dev/null || true
        server_pid=
    fi
}
trap stop_server EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

server_test=false
for file in "${files[@]}"; do
    case "$(basename "$file")" in
        tst_aurora.qml | tst_detailtiles.qml | tst_iss.qml) server_test=true ;;
    esac
done
if [ "$server_test" = true ]; then
    # No proxy: the loopback server is reached directly.
    unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY all_proxy ALL_PROXY
    export no_proxy=127.0.0.1 NO_PROXY=127.0.0.1
    # The background process may create its log only after the first read of it below.
    : >"$server_log"
    node tests/clouds/server.mjs "$aurora_dir" >"$server_log" 2>&1 &
    server_pid=$!
    port=
    for _ in $(seq 100); do
        port=$(sed -nE 's/^listening ([0-9]+)$/\1/p' "$server_log" | head -n1)
        [ -n "$port" ] && break
        kill -0 "$server_pid" 2>/dev/null || break
        sleep 0.1
    done
    [ -n "$port" ] || { cat "$server_log" >&2; fail "the loopback server did not start"; }
    echo "pacing-test: loopback server on 127.0.0.1:$port"
    printf '// Generated by tools/pacing-test.sh.\nexport const BASE = "http://127.0.0.1:%s";\n' "$port" >"$out_dir/server.mjs"
fi

# Runs one test file on its own Xvfb display, for both the renderer probe and the tests, and
# exits with the run's status. --auto-display lets the X server bind the first free display
# itself (Xvfb -displayfd); with a failed server start xvfb-run reports DISPLAY ":" without a
# number. Xvfb reports the display only once it accepts connections, so xvfb-run's fixed start
# delay is set to zero (--wait=0). Xvfb's output goes through a pipe into the file's Xvfb log
# because xvfb-run truncates its error file on exit; the log holds harmless xkbcomp keysym
# warnings and is shown only on failure.
run_file() {
    local file=$1 name
    name=$(basename "$file" .qml)
    earthlive_scratch_env "build/scratch/pacing-$name"
    # tests/pacing/tst_globecost.qml compiles the same shaders in several windows of its process: without Mesa's
    # shader cache each window compiles them again, Qt's own cache of program binaries or not.
    [ "$name" != tst_globecost ] || export MESA_SHADER_CACHE_DISABLE=true
    local status=0
    xvfb-run --auto-display --wait=0 --error-file=>(cat >"$out_dir/$name-xvfb.log") bash -c '
        if [ "$DISPLAY" = ":" ]; then
            echo "pacing-test: xvfb-run did not report a display number" >&2
            exit 1
        fi
        echo "pacing-test: display $DISPLAY"
        glxinfo -B | grep -E "OpenGL (renderer|version) string"
        # KI18n'"'"'s QML library is preloaded, so it starts on the main thread as in the Plasma
        # hosts, which link it; loaded lazily by the QML type loader it warns about its event filter.
        LD_PRELOAD="$EARTHLIVE_KI18N_QML_LIBRARY" qmltestrunner -input "$1"
    ' pacing "$file" >"$out_dir/$name.log" 2>&1 || status=$?
    # Let the log pipe drain; it closes once Xvfb has exited.
    wait "$!" || true
    exit "$status"
}

pids=()
for file in "${files[@]}"; do
    run_file "$file" &
    pids+=("$!")
done

# Checks one file's finished run; prints its log and verdict and returns non-zero on failure,
# after printing the reason as "pacing-test: <name>: FAIL: <reason>".
check_file() {
    local file=$1 status=$2 name
    name=$(basename "$file" .qml)
    local log="$out_dir/$name.log" xvfb_log="$out_dir/$name-xvfb.log"
    echo "pacing-test: $file"
    cat "$log"
    if [ "$status" -ne 0 ]; then
        if [ -s "$xvfb_log" ]; then
            echo "pacing-test: $name: Xvfb log:" >&2
            cat "$xvfb_log" >&2
        fi
        echo "pacing-test: $name: FAIL: the headless test run exited with status $status" >&2
        return 1
    fi

    local renderer
    renderer=$(grep -m1 "OpenGL renderer string" "$log" || true)
    case "$renderer" in
        *llvmpipe*) echo "pacing-test: $name: renderer: ${renderer#*: }" ;;
        *)
            echo "pacing-test: $name: FAIL: the Xvfb display does not use Mesa llvmpipe (${renderer:-no renderer reported})" >&2
            return 1
            ;;
    esac

    local totals line skipped
    totals=$(grep "^Totals:" "$log" || true)
    if [ -z "$totals" ]; then
        echo "pacing-test: $name: FAIL: qmltestrunner reported no totals" >&2
        return 1
    fi
    while read -r line; do
        skipped=$(sed -E 's/.* ([0-9]+) skipped.*/\1/' <<<"$line")
        if [ "$skipped" != 0 ]; then
            echo "pacing-test: $name: FAIL: skipped tests: $line" >&2
            return 1
        fi
    done <<<"$totals"
    echo "pacing-test: $name: PASS"
}

failed=()
for i in "${!files[@]}"; do
    status=0
    wait "${pids[$i]}" || status=$?
    check_file "${files[$i]}" "$status" || failed+=("$(basename "${files[$i]}" .qml)")
done

if [ -n "$server_pid" ]; then
    stop_server
    # The ETag travels in the URL fragment of the image cache key; HTTP never sends it.
    if grep -E '^(HEAD|GET|POST) .*#' "$server_log"; then
        echo "pacing-test: FAIL: a request target with a URL fragment reached the loopback server" >&2
        failed+=("server")
    fi
    aurora_requests=$(grep -cE '^(HEAD|GET) /[A-Za-z0-9_-]+/json/ovation_aurora_latest\.json' "$server_log" || true)
    map_requests=$(grep -cE '^(HEAD|GET) /[A-Za-z0-9_-]+/images/' "$server_log" || true)
    orbit_requests=$(grep -cE '^(HEAD|GET) /[A-Za-z0-9_-]+/NORAD/' "$server_log" || true)
    echo "pacing-test: $aurora_requests aurora, $map_requests cloud-map and $orbit_requests orbit requests reached the loopback server"
    [ "${#failed[@]}" -eq 0 ] || echo "pacing-test: loopback server log: $server_log" >&2
fi

[ "${#failed[@]}" -eq 0 ] || fail "${failed[*]}"
echo "pacing-test: PASS (${#files[@]} files)"
