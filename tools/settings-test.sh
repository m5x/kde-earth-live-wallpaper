#!/usr/bin/env bash
# Headless settings-page tests: runs tests/settings/ (qmltestrunner) against the assembled
# package (build/package, see tools/build.sh) in the render tests' environment: the xcb platform
# plugin on an Xvfb display, the OpenGL RHI and Mesa llvmpipe. Two passes:
#
# 1. tst_settingspage.qml under the gate's C locale: the page through both hosts' cfg_ protocols
#    (tests/settings/SettingsHost.qml), each control, Defaults, place search, shipped copy, layout,
#    the sections per body and the screenshots of each section, and of the sections that change with
#    another body with Jupiter or the Sun shown or in an ISS view (saved in build/screenshots/).
# 2. tst_translation.qml under a German locale (LANG=de_DE.UTF-8, LANGUAGE=de) with a pseudo
#    catalog: tools/extract-messages.sh writes the template, every message is translated to
#    "⟦<message>⟧" and the catalog is installed as
#    build/settings/share/locale/de/LC_MESSAGES/plasma_wallpaper_io.github.m5x.earthlive.mo, with
#    build/settings/share first in XDG_DATA_DIRS. The pass covers the settings page, the info line and
#    the night sky's names (SkyNames.qml, SkyLabels.qml). KI18n translates through gettext, which needs a
#    glibc locale for de_DE.UTF-8: the dev shell's EARTHLIVE_TEST_LOCALE_ARCHIVE provides it.
#
# Fails on a failing, erroring or skipped test, on a test file that does not load, and on any
# warning (QWARN) in a log. Writes its logs and the catalog to build/settings/. The X server picks
# its own free display.
#
# Usage: tools/settings-test.sh
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

out_dir=build/settings
domain=plasma_wallpaper_io.github.m5x.earthlive

fail() {
    echo "settings-test: FAIL: $*" >&2
    exit 1
}

[ -f build/package/contents/ui/config.qml ] ||
    fail "build/package is missing; run tools/build.sh first"
[ -f "${EARTHLIVE_KI18N_QML_LIBRARY:-}" ] ||
    fail "EARTHLIVE_KI18N_QML_LIBRARY does not name KI18n's QML library; run in the dev shell"
[ -f "${EARTHLIVE_TEST_LOCALE_ARCHIVE:-}" ] ||
    fail "EARTHLIVE_TEST_LOCALE_ARCHIVE does not name a glibc locale archive; run in the dev shell"

. tools/scratch-env.sh
earthlive_scratch_env build/scratch/settings

rm -rf "$out_dir" build/screenshots/settings-*.png
mkdir -p "$out_dir/share/locale/de/LC_MESSAGES" build/screenshots

# The pseudo catalog of the translation pass.
tools/extract-messages.sh "$out_dir/$domain.pot"
msginit --no-translator --locale=de_DE.UTF-8 -i "$out_dir/$domain.pot" -o "$out_dir/de.po" 2>/dev/null
msgen "$out_dir/de.po" | msgfilter --keep-header -o "$out_dir/pseudo.po" sed -e '1s/^/⟦/' -e '$s/$/⟧/'
msgfmt -o "$out_dir/share/locale/de/LC_MESSAGES/$domain.mo" "$out_dir/pseudo.po"

# LANG alone decides the locale (the gate environment sets C.UTF-8); LC_* variables inherited from
# the caller's session would change number and date formats.
unset LC_ALL LC_CTYPE LC_NUMERIC LC_TIME LC_COLLATE LC_MONETARY LC_MESSAGES LC_PAPER LC_NAME LC_ADDRESS \
    LC_TELEPHONE LC_MEASUREMENT LC_IDENTIFICATION
export TZ=UTC
export QT_QPA_PLATFORM=xcb
export QSG_RHI_BACKEND=opengl
# SettingsHost.qml and the shipped-copy test read main.xml and CREDITS.md with XMLHttpRequest.
export QML_XHR_ALLOW_FILE_READ=1

# Runs one qmltestrunner pass on its own Xvfb display (large enough for the whole page, so the
# tests can click every control and grab every section); $1 log name, $2 test file, then
# environment assignments for the pass.
run_pass() {
    local name=$1 file=$2
    shift 2
    local log="$out_dir/$name.log" xvfb_log="$out_dir/$name-xvfb.log" status=0
    env "$@" xvfb-run --auto-display --server-args="-screen 0 1280x4100x24" \
        --error-file=>(cat >"$xvfb_log") bash -c '
        if [ "$DISPLAY" = ":" ]; then
            echo "settings-test: xvfb-run did not report a display number" >&2
            exit 1
        fi
        echo "settings-test: display $DISPLAY"
        glxinfo -B | grep -E "OpenGL (renderer|version) string"
        # KI18n'"'"'s QML library is preloaded, so it starts on the main thread as in the Plasma
        # hosts, which link it; loaded lazily by the QML type loader it warns about its event filter.
        LD_PRELOAD="$EARTHLIVE_KI18N_QML_LIBRARY" qmltestrunner -input "$1"
    ' settings "$file" >"$log" 2>&1 || status=$?
    wait "$!" || true
    cat "$log"
    if [ "$status" -ne 0 ]; then
        [ -s "$xvfb_log" ] && { echo "settings-test: Xvfb log:" >&2; cat "$xvfb_log" >&2; }
        fail "$name: the headless test run exited with status $status"
    fi
    local renderer
    renderer=$(grep -m1 "OpenGL renderer string" "$log" || true)
    case "$renderer" in
        *llvmpipe*) ;;
        *) fail "$name: the Xvfb display does not use Mesa llvmpipe (${renderer:-no renderer reported})" ;;
    esac
    local totals
    totals=$(grep "^Totals:" "$log" || true)
    [ -n "$totals" ] || fail "$name: qmltestrunner reported no totals"
    while read -r line; do
        skipped=$(sed -E 's/.* ([0-9]+) skipped.*/\1/' <<<"$line")
        [ "$skipped" = 0 ] || fail "$name: skipped tests: $line"
    done <<<"$totals"
    if grep -q "^QWARN" "$log"; then
        grep "^QWARN" "$log" >&2
        fail "$name: warnings in the log"
    fi
    echo "settings-test: $name: PASS"
}

run_pass settings tests/settings/tst_settingspage.qml
run_pass translation tests/settings/tst_translation.qml \
    LANG=de_DE.UTF-8 LANGUAGE=de LOCALE_ARCHIVE="$EARTHLIVE_TEST_LOCALE_ARCHIVE" \
    XDG_DATA_DIRS="$PWD/$out_dir/share:${XDG_DATA_DIRS:-/usr/share}"

for section in body view place motion clouds display about place-jupiter motion-jupiter clouds-jupiter display-jupiter; do
    [ -s "build/screenshots/settings-$section.png" ] || fail "no screenshot of the $section section"
done
echo "settings-test: screenshots in build/screenshots/"
echo "settings-test: PASS"
