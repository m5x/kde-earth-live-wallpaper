#!/usr/bin/env bash
# The verification gate. Run it in the dev shell:
#
#     nix develop --command tools/verify.sh
#
# `nix flake check` runs this same script in the Nix sandbox (checks.gate).
# It reads the working tree directly (no git), needs no network once the dev shell
# is realised (the tests of the steps (h), (i) and (l) use servers on 127.0.0.1
# only), and writes only below build/.
#
# Step (a) assembles build/package first; every other step reads only build/package and
# the working tree and writes only its own output and scratch directories. Step (g), which
# measures city searches against a per-keystroke budget, then runs alone; the other steps run
# concurrently with each other. The output of each of (b) to (m) goes to build/gate/<step>.log;
# the gate prints the steps in order (a) to (m), each with its header, its full output and
# its status and duration. Every step runs to completion; the gate then fails naming every
# failed step, or ends with "gate: PASS (<seconds>s)". An interrupt or termination stops
# every running step with everything it started.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

start=$EPOCHSECONDS
plugin_id=io.github.m5x.earthlive
gate_dir=build/gate

. tools/scratch-env.sh
earthlive_scratch_env build/scratch/gate

fail() {
    echo "gate: FAIL: $*" >&2
    exit 1
}

# Whole seconds from $1 (EPOCHREALTIME) to now.
elapsed() {
    local now=$EPOCHREALTIME
    echo $(((${now/[.,]/} - ${1/[.,]/}) / 1000000))
}

step_b() {
    node tools/check-credits.mjs CREDITS.md build/package/contents/textures build/package/contents/data
}

step_c() {
    earthlive_scratch_env build/scratch/gate-c
    local qml_files
    mapfile -d '' qml_files < <(find package \( -name '*.qml' -o -name '*.mjs' \) -type f -print0 | sort -z)
    [ "${#qml_files[@]}" -gt 0 ] || fail "no QML or JavaScript files found under package/"
    printf '    %s\n' "${qml_files[@]}"
    qmllint -E -W 0 "${qml_files[@]}"
    echo "qmllint: no warnings"
}

step_d() {
    earthlive_scratch_env build/scratch/gate-d
    node tools/check-metadata.mjs
    kpackagetool6 --type Plasma/Wallpaper --install build/package
    local listed
    listed=$(kpackagetool6 --type Plasma/Wallpaper --list)
    grep -qx "$plugin_id" <<<"$listed" ||
        fail "kpackagetool6 --list does not show $plugin_id"
    local installed="$XDG_DATA_HOME/plasma/wallpapers/$plugin_id" file src name
    for file in metadata.json contents/config/main.xml contents/ui/main.qml contents/ui/EarthView.qml \
        contents/ui/RedrawScheduler.qml contents/ui/CloudLayer.qml contents/ui/WallpaperView.qml \
        contents/ui/DefaultPlace.qml contents/ui/TimeZoneSource.qml contents/ui/PlaceReadings.qml \
        contents/ui/astronomy.mjs contents/ui/sky.mjs contents/ui/camera.mjs contents/ui/pacing.mjs contents/ui/clouds.mjs contents/ui/cloudpack.mjs contents/ui/cloud-worker.mjs \
        contents/ui/sunimage.mjs contents/ui/SunImageLayer.qml \
        contents/ui/aurora.mjs contents/ui/aurora-worker.mjs contents/ui/AuroraLayer.qml \
        contents/ui/detail.mjs contents/ui/DetailTiles.qml contents/ui/DetailFolder.qml contents/ui/DetailPack.qml \
        contents/ui/config.mjs contents/ui/flight.mjs contents/ui/place.mjs contents/ui/citysearch.mjs \
        contents/ui/config.qml contents/ui/settings/ViewSection.qml contents/ui/settings/PlaceSection.qml \
        contents/ui/settings/MotionSection.qml contents/ui/settings/CloudsSection.qml \
        contents/ui/settings/DisplaySection.qml contents/ui/settings/AboutSection.qml contents/ui/settings/BodySection.qml contents/ui/settingslogic.mjs \
        contents/ui/infoline.mjs contents/ui/InfoLine.qml contents/ui/SkyNames.qml \
        contents/ui/NightSky.qml contents/ui/StarField.qml contents/ui/MilkyWay.qml contents/ui/SkyLabels.qml \
        contents/ui/skylayout.mjs contents/ui/shadow.mjs contents/ui/earthmoon.mjs contents/ui/sgp4.mjs contents/ui/iss.mjs contents/ui/isspasses.mjs contents/ui/issorbit.mjs contents/ui/IssOrbit.qml contents/ui/IssStore.qml contents/ui/IssLayer.qml contents/ui/IssModel.qml contents/ui/SkyBodies.qml contents/ui/skybodies.mjs contents/ui/SkyBodyNames.qml contents/ui/bodylook.mjs contents/ui/BodyNames.qml \
        contents/data/cities.mjs contents/data/default-places.mjs contents/data/sky-labels.mjs \
        contents/data/sky-tables.mjs contents/data/moon-series.mjs contents/data/iss-model.mjs contents/textures/day.ktx contents/textures/night-linear.ktx \
        contents/textures/normal-specular.png contents/textures/relief-water.ktx contents/textures/relief-water-coarse.ktx \
        contents/textures/clouds.jpg contents/textures/star-table.png \
        contents/textures/sky-lines.png contents/textures/milkyway.ktx contents/textures/moon-sky.jpg \
        contents/textures/iss-model.png \
        contents/textures/planets/moon.jpg contents/textures/planets/mercury.jpg contents/textures/planets/venus.jpg \
        contents/textures/planets/mars.jpg contents/textures/planets/jupiter.jpg contents/textures/planets/saturn.jpg \
        contents/textures/planets/uranus.jpg contents/textures/planets/neptune.jpg \
        contents/textures/planets/saturn-ring.png; do
        [ -f "$installed/$file" ] || fail "installed package lacks $file"
    done
    shopt -s nullglob
    for src in shaders/*.frag shaders/*.vert; do
        name=$(basename "$src")
        [ -f "$installed/contents/shaders/$name.qsb" ] ||
            fail "installed package lacks contents/shaders/$name.qsb"
    done
    shopt -u nullglob
    echo "kpackagetool6: $plugin_id installed with all files"
}

step_e() {
    tools/render-test.sh
}

step_f() {
    earthlive_scratch_env build/scratch/gate-f
    node --test 'tests/node/**/*.test.mjs'
}

step_g() {
    earthlive_scratch_env build/scratch/gate-g
    # Non-visual tests: the offscreen platform suffices. qmltestrunner exits non-zero on a
    # failing test and on a test file that does not load (for example a broken import).
    # KI18n's QML library is preloaded so that it starts on the main thread, as in
    # tools/settings-test.sh (tests/qml/tst_skydata.qml creates a KI18nContext).
    # tests/qml/tst_places.qml reads its process's CPU time from /proc/self/stat with XMLHttpRequest.
    export QML_XHR_ALLOW_FILE_READ=1
    LD_PRELOAD="$EARTHLIVE_KI18N_QML_LIBRARY" QT_QPA_PLATFORM=offscreen qmltestrunner -input tests/qml
}

step_h() {
    tools/pacing-test.sh
}

step_i() {
    tools/clouds-test.sh
}

step_j() {
    tools/settings-test.sh
}

step_k() {
    tools/readme-pictures.sh
}

step_l() {
    tools/detail-pack-test.sh
}

step_m() {
    tools/plasma-host-test.sh
}

steps=(b c d e f g h i j k l m)
alone_steps=(g)
concurrent_steps=(b c d e f h i j k l m)
declare -A titles=(
    [a]="compile shaders with qsb and assemble build/package"
    [b]="every shipped texture and data file is named in CREDITS.md"
    [c]="qmllint on the package"
    [d]="metadata and kpackagetool6 install into a scratch data directory"
    [e]="headless render tests"
    [f]="Node tests"
    [g]="QML tests"
    [h]="headless pacing tests"
    [i]="live-cloud, live Sun image, aurora and ISS orbit tests against a loopback server"
    [j]="headless settings page and translation tests"
    [k]="README pictures regenerate byte-identically"
    [l]="the detail pack installs and is removed, and the wallpaper finds it and draws its tiles"
    [m]="the installed package loads in plasmashell on two screens and in the lock screen's greeter"
)

rm -rf "$gate_dir"
mkdir -p "$gate_dir"

echo
echo "==> (a) ${titles[a]}"
a_start=$EPOCHREALTIME
status=0
tools/build.sh || status=$?
if [ "$status" -ne 0 ]; then
    echo "(a) FAIL (status $status, $(elapsed "$a_start")s)"
    fail "failed steps: (a); every other step needs build/package ($((EPOCHSECONDS - start))s)"
fi
echo "(a) PASS ($(elapsed "$a_start")s)"

# Every concurrent step runs as its own job in its own process group (job control is on
# while they start), so stopping the gate can signal each step together with everything it
# started: Xvfb, qmltestrunner, the loopback server.
declare -A pids=()
stop_steps() {
    local letter
    for letter in "${!pids[@]}"; do
        kill -TERM -- "-${pids[$letter]}" 2>/dev/null || true
    done
    for letter in "${!pids[@]}"; do
        wait "${pids[$letter]}" 2>/dev/null || true
    done
    pids=()
}
trap stop_steps EXIT
trap 'stop_steps; trap - INT; kill -INT $$' INT
trap 'stop_steps; trap - TERM; kill -TERM $$' TERM

# Runs step $1 with its output in its log; writes its exit status and duration to
# build/gate/<step>.status when it ends. The step's subshell is not part of an AND-OR list,
# so `set -e` stays in force inside it.
run_step() {
    local letter=$1 step_start=$EPOCHREALTIME status
    trap - EXIT INT TERM
    set +e
    (
        set -e
        "step_$letter"
    ) >"$gate_dir/$letter.log" 2>&1 </dev/null
    status=$?
    echo "$status $(elapsed "$step_start")" >"$gate_dir/$letter.status"
    exit "$status"
}

start_step() {
    set -m
    run_step "$1" &
    pids[$1]=$!
    set +m
}

finish_step() {
    if [ -n "${pids[$1]:-}" ]; then
        wait "${pids[$1]}" || true
        unset "pids[$1]"
    fi
}

# (g) holds a CPU-time assertion (each city search in the QML engine within one 60 Hz frame,
# tests/qml/tst_places.qml), so it runs alone before the other steps start and their load
# does not enter its measurement.
for letter in "${alone_steps[@]}"; do
    start_step "$letter"
    finish_step "$letter"
done
for letter in "${concurrent_steps[@]}"; do
    start_step "$letter"
done

failed=()
for letter in "${steps[@]}"; do
    finish_step "$letter"
    echo
    echo "==> ($letter) ${titles[$letter]}"
    cat "$gate_dir/$letter.log"
    status=1 seconds=?
    [ -f "$gate_dir/$letter.status" ] && read -r status seconds <"$gate_dir/$letter.status"
    if [ "$status" -eq 0 ]; then
        echo "($letter) PASS (${seconds}s)"
    else
        echo "($letter) FAIL (status $status, ${seconds}s)"
        failed+=("($letter)")
    fi
done

echo
[ "${#failed[@]}" -eq 0 ] || fail "failed steps: ${failed[*]} ($((EPOCHSECONDS - start))s)"
echo "gate: PASS ($((EPOCHSECONDS - start))s)"
