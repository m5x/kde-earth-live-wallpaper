#!/usr/bin/env bash
# Headless settings-page tests: runs tests/settings/ (qmltestrunner) against the assembled
# package (build/package, see tools/build.sh) in the render tests' environment: the xcb platform
# plugin on an Xvfb display, the OpenGL RHI and Mesa llvmpipe. The passes:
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
# 3. tst_detailpack.qml, one function per pass: the page with an installed, an incomplete, another format's and an
#    unreadable detail pack, each under both locales, and with one that a server on 127.0.0.1
#    (tests/clouds/server.mjs) deletes while the page is open. Each state is a data directory
#    (tests/settings/detail-pack-states.mjs) in build/settings/detail-pack/; all but the deleted one lie below a
#    directory there whose name has characters that mean something in a URL. The passes 1 and 2 run without a pack.
#
# A stand-in for xdg-open is first in PATH, so no click reaches a browser: it notes the address it is given in
# build/settings/opened-addresses.txt.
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

# No click may reach a browser: Qt opens an address with the first xdg-open in PATH.
mkdir -p "$out_dir/bin"
: >"$out_dir/opened-addresses.txt"
printf '#!%s\nprintf "%%s\\n" "$*" >>%q\n' "$BASH" "$PWD/$out_dir/opened-addresses.txt" >"$out_dir/bin/xdg-open"
chmod +x "$out_dir/bin/xdg-open"
export PATH="$PWD/$out_dir/bin:$PATH"

# The states of the detail pack, and the server that deletes one of them. That one lies at an ordinary path, the
# others below a directory whose name has "#", "?", "%" before two hexadecimal digits and before anything else, a
# space and a letter outside ASCII.
odd='d #?%41%é'
node tests/settings/detail-pack-states.mjs "$out_dir/detail-pack"
node tests/settings/detail-pack-states.mjs "$out_dir/detail-pack/$odd"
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
trap stop_server EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
# The background process may create its log only after the first read of it below.
: >"$out_dir/server.log"
node tests/clouds/server.mjs "$out_dir/detail-pack/removed" >"$out_dir/server.log" 2>&1 &
server_pid=$!
port=
for _ in $(seq 100); do
    port=$(sed -nE 's/^listening ([0-9]+)$/\1/p' "$out_dir/server.log" | head -n1)
    [ -n "$port" ] && break
    kill -0 "$server_pid" 2>/dev/null || break
    sleep 0.1
done
[ -n "$port" ] || { cat "$out_dir/server.log" >&2; fail "the loopback server did not start"; }
printf '// Generated by tools/settings-test.sh.\nexport const BASE = "http://127.0.0.1:%s";\n' "$port" >"$out_dir/server.mjs"

# Runs one qmltestrunner pass on its own Xvfb display (large enough for the whole page, so the
# tests can click every control and grab every section); $1 log name, $2 test file or
# <file>@<TestCase>::<function> for one function, which must then have passed, then environment
# assignments for the pass.
run_pass() {
    local name=$1 file=${2%%@*} only=
    [ "$file" = "$2" ] || only=${2#*@}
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
        LD_PRELOAD="$EARTHLIVE_KI18N_QML_LIBRARY" qmltestrunner -input "$@"
    ' settings "$file" ${only:+"$only"} >"$log" 2>&1 || status=$?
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
    if [ -n "$only" ] && ! grep -qF "::$only()" <(grep '^PASS ' "$log"); then
        fail "$name: $only did not run"
    fi
    if grep -q "^QWARN" "$log"; then
        grep "^QWARN" "$log" >&2
        fail "$name: warnings in the log"
    fi
    echo "settings-test: $name: PASS"
}

run_pass settings tests/settings/tst_settingspage.qml
run_pass translation tests/settings/tst_translation.qml \
    LANG=de_DE.UTF-8 LANGUAGE=de LOCALE_ARCHIVE="$EARTHLIVE_TEST_LOCALE_ARCHIVE" \
    XDG_DATA_DIRS="$PWD/$out_dir/share:$XDG_DATA_DIRS"
states=$PWD/$out_dir/detail-pack
for state in complete:test_complete incomplete:test_incomplete other-format:test_otherFormat unreadable:test_unreadable; do
    test="tests/settings/tst_detailpack.qml@DetailPackPage::${state#*:}"
    run_pass "detail-pack-${state%%:*}" "$test" XDG_DATA_HOME="$states/$odd/${state%%:*}"
    run_pass "detail-pack-${state%%:*}-translation" "$test" XDG_DATA_HOME="$states/$odd/${state%%:*}" \
        LANG=de_DE.UTF-8 LANGUAGE=de LOCALE_ARCHIVE="$EARTHLIVE_TEST_LOCALE_ARCHIVE" \
        XDG_DATA_DIRS="$PWD/$out_dir/share:$XDG_DATA_DIRS"
done
run_pass detail-pack-removed "tests/settings/tst_detailpack.qml@DetailPackPage::test_removed" \
    XDG_DATA_HOME="$states/removed" XDG_DATA_DIRS="$states/removed/system:$XDG_DATA_DIRS"
stop_server

for section in body view place motion clouds display about place-jupiter motion-jupiter clouds-jupiter display-jupiter \
    display-detail-installed display-detail-incomplete display-detail-other-format display-detail-unreadable; do
    [ -s "build/screenshots/settings-$section.png" ] || fail "no screenshot of the $section section"
done
echo "settings-test: screenshots in build/screenshots/"
echo "settings-test: PASS"
