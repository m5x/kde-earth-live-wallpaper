#!/usr/bin/env bash
# The verification gate. Run it in the dev shell:
#
#     nix develop --command tools/verify.sh
#
# `nix flake check` runs this same script in the Nix sandbox (checks.gate).
# It reads the working tree directly (no git), needs no network once the dev shell
# is realised (the live-cloud tests use a server on 127.0.0.1 only), and writes only
# below build/.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

start=$(date +%s)
plugin_id=io.github.m5x.earthlive

. tools/scratch-env.sh
earthlive_scratch_env build/scratch/gate

step() {
    echo
    echo "==> $*"
}

fail() {
    echo "gate: FAIL: $*" >&2
    exit 1
}

step "(a) compile shaders with qsb and assemble build/package"
tools/build.sh

step "(b) every shipped texture and data file is named in CREDITS.md"
node tools/check-credits.mjs CREDITS.md build/package/contents/textures build/package/contents/data

step "(c) qmllint on the package"
mapfile -d '' qml_files < <(find package \( -name '*.qml' -o -name '*.mjs' \) -type f -print0 | sort -z)
[ "${#qml_files[@]}" -gt 0 ] || fail "no QML or JavaScript files found under package/"
printf '    %s\n' "${qml_files[@]}"
qmllint -E -W 0 "${qml_files[@]}"
echo "qmllint: no warnings"

step "(d) metadata and kpackagetool6 install into a scratch data directory"
node tools/check-metadata.mjs
kpackagetool6 --type Plasma/Wallpaper --install build/package
listed=$(kpackagetool6 --type Plasma/Wallpaper --list)
grep -qx "$plugin_id" <<<"$listed" ||
    fail "kpackagetool6 --list does not show $plugin_id"
installed="$XDG_DATA_HOME/plasma/wallpapers/$plugin_id"
for file in metadata.json contents/config/main.xml contents/ui/main.qml contents/ui/EarthView.qml \
    contents/ui/RedrawScheduler.qml contents/ui/CloudLayer.qml contents/ui/WallpaperView.qml \
    contents/ui/DefaultPlace.qml contents/ui/TimeZoneSource.qml contents/ui/PlaceReadings.qml \
    contents/ui/astronomy.mjs contents/ui/camera.mjs contents/ui/pacing.mjs contents/ui/clouds.mjs \
    contents/ui/config.mjs contents/ui/flight.mjs contents/ui/place.mjs contents/ui/citysearch.mjs \
    contents/ui/config.qml contents/ui/settings/ViewSection.qml contents/ui/settings/PlaceSection.qml \
    contents/ui/settings/MotionSection.qml contents/ui/settings/CloudsSection.qml \
    contents/ui/settings/DisplaySection.qml contents/ui/settings/AboutSection.qml contents/ui/settingslogic.mjs \
    contents/ui/infoline.mjs contents/ui/InfoLine.qml \
    contents/data/cities.mjs contents/data/default-places.mjs contents/textures/day.jpg \
    contents/textures/night.jpg contents/textures/normal-specular.png contents/textures/clouds.jpg; do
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

step "(e) headless render tests"
tools/render-test.sh

step "(f) Node tests"
node --test 'tests/node/**/*.test.mjs'

step "(g) QML tests"
# Non-visual tests: the offscreen platform suffices. qmltestrunner exits non-zero on a
# failing test and on a test file that does not load (for example a broken import).
QT_QPA_PLATFORM=offscreen qmltestrunner -input tests/qml

step "(h) headless pacing tests"
tools/pacing-test.sh

step "(i) live-cloud tests against a loopback server"
tools/clouds-test.sh

step "(j) headless settings page and translation tests"
tools/settings-test.sh

step "(k) README pictures regenerate byte-identically"
tools/readme-pictures.sh

end=$(date +%s)
echo
echo "gate: PASS ($((end - start))s)"
