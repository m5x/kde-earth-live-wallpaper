#!/usr/bin/env bash
# Runs a real host of the wallpaper without a display: plasmashell with two screens, or the lock screen's greeter
# (kscreenlocker_greet --testing), on an Xvfb display with Mesa llvmpipe, a session bus of its own and a scratch HOME
# and XDG directories. It installs the package with kpackagetool6 and selects it with the settings that send no
# request (below), the info line on, and the frame counter on, so each screen logs one "earthlive-pacing" line a
# minute. plasmashell makes its default panel, at the bottom of screen A; screen B has none.
#
# plasmashell learns the order of its screens from KWin's Wayland protocol only and shows no desktop without it, so
# a preloaded shim (tools/plasma-host/output-order.cpp) gives it the order in which Qt lists them.
#
# Writes build/plasma-host/<host>.log and, at the end, build/plasma-host/<host>.png, a picture of the display.
# Runs for <seconds>; with --until-counted it ends as soon as every screen has logged its line. Fails when the host
# ends by itself, does not end when told to, or plasmashell shows no two desktops. The settings given as
# <Entry>=<value> come after those above and override them. A run without any cannot reach a server, whatever the
# package does; a run with some can.
#
# With --then, the running plasmashell then evaluates <desktop script> (Plasma's desktop scripting, for example
# "panels()[0].location = 'left'"), and a second picture is written to build/plasma-host/desktop-then.png: one 5 s
# later, or with --then-until the first one for which <command>, run by bash with the picture's path as $1, succeeds.
# When none does within 60 s, the last picture stays and the run goes on. Fails when plasmashell refuses the script.
#
# Usage: tools/plasma-host.sh desktop|lockscreen [--until-counted] [--then <desktop script> [--then-until <command>]]
#            <seconds> [<Entry>=<value>...]
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

fail() {
    echo "plasma-host: FAIL: $*" >&2
    exit 1
}

plugin_id=io.github.m5x.earthlive
host=${1:-}
case "$host" in
    desktop) size=2560x720 screens=2 ;;
    lockscreen) size=1280x720 screens=1 ;;
    *) fail "the first argument is desktop or lockscreen; see the usage in this file" ;;
esac
shift
until_counted=false then_script= then_until=
while [[ "${1:-}" == --* ]]; do
    case "$1" in
        --until-counted) until_counted=true ;;
        --then | --then-until)
            [ "$host" = desktop ] && [ -n "${2:-}" ] || fail "$1 needs a value and the host desktop"
            if [ "$1" = --then ]; then then_script=$2; else then_until=$2; fi
            shift
            ;;
        *) fail "unknown option $1" ;;
    esac
    shift
done
[ -n "$then_script" ] || [ -z "$then_until" ] || fail "--then-until needs --then"
[[ "${1:-}" =~ ^[1-9][0-9]*$ ]] || fail "the number of seconds is missing"
seconds=$1
shift
for entry in "$@"; do
    [[ "$entry" == ?*=* ]] || fail "'$entry' is not of the form <Entry>=<value>"
done

[ -f build/package/contents/ui/main.qml ] || fail "build/package is missing; run tools/build.sh first"
[ -d "${EARTHLIVE_PLASMA_HOST:-}" ] || fail "EARTHLIVE_PLASMA_HOST does not name the hosts; run in the dev shell"

# No request leaves the machine: the bundled clouds, and no live Sun image, aurora forecast or orbit of the ISS.
entries=(Clouds=bundled SunLiveImage=false Auroras=false Iss=false InfoLine=true DebugFrameCounter=true "$@")

out_dir=build/plasma-host
mkdir -p "$out_dir"
log="$PWD/$out_dir/$host.log"
picture="$PWD/$out_dir/$host.png"
then_picture="$PWD/$out_dir/$host-then.png"
rm -f "$log" "$picture" "$then_picture"

. tools/scratch-env.sh
earthlive_scratch_env "build/scratch/plasma-host-$host"
kpackagetool6 --type Plasma/Wallpaper --install build/package

# The hosts' wrappers bring their own QML modules and plugins; the dev shell's would come first.
unset QML_IMPORT_PATH QT_PLUGIN_PATH LD_PRELOAD QT_LOGGING_RULES
. "$EARTHLIVE_PLASMA_HOST/env.sh"
export PATH="$EARTHLIVE_PLASMA_HOST/bin:$PATH"
# Nothing of the desktop this runs on: not its compositor, its session manager or the system's bus.
unset WAYLAND_DISPLAY SESSION_MANAGER
export DBUS_SYSTEM_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/no-system-bus"
export QT_QPA_PLATFORM=xcb QT_FORCE_STDERR_LOGGING=1
# The settings keep only a package offline that reads them; one whose configuration is broken falls back to the
# defaults and asks the real servers. A proxy that refuses every connection stops its requests too.
if [ $# -eq 0 ]; then
    export http_proxy=http://127.0.0.1:9 https_proxy=http://127.0.0.1:9 all_proxy=http://127.0.0.1:9
    unset no_proxy
fi
# With the file: a message of the package then always names it, also one from console.warn.
export QT_MESSAGE_PATTERN='%{type} %{if-category}%{category}: %{endif}%{file}: %{message}'

if [ "$host" = desktop ]; then
    export XDG_CURRENT_DESKTOP=KDE KDE_FULL_SESSION=true KDE_SESSION_VERSION=6 XDG_SESSION_TYPE=x11
    # The settings are written before the wallpaper is selected, so it never runs with the defaults.
    script="for (const d of desktops()) { d.currentConfigGroup = ['Wallpaper', '$plugin_id', 'General'];"
    for entry in "${entries[@]}"; do
        script+=" d.writeConfig('${entry%%=*}', '${entry#*=}');"
    done
    script+=" d.wallpaperPlugin = '$plugin_id'; print('screen ' + d.screen + ';'); }"
else
    script=
    {
        printf '[Greeter]\nWallpaperPlugin=%s\n\n[Greeter][Wallpaper][%s][General]\n' "$plugin_id" "$plugin_id"
        printf '%s\n' "${entries[@]}"
    } >"$XDG_CONFIG_HOME/kscreenlockerrc"
fi
export plugin_id host screens until_counted seconds log picture script then_script then_until then_picture

# end_host <pid>: ends the host; one that does not end within 10 s, for example because its GUI thread is stuck, is
# killed and reported.
end_host() {
    local i
    kill "$1" 2>/dev/null || return 0
    for ((i = 0; i < 100; i++)); do
        kill -0 "$1" 2>/dev/null || return 0
        sleep 0.1
    done
    kill -KILL "$1" 2>/dev/null || return 0
    echo "plasma-host: $host did not end and was killed"
    return 1
}

# evaluate <desktop script>: runs it in plasmashell and prints the D-Bus answer.
evaluate() {
    dbus-send --session --print-reply --dest=org.kde.plasmashell /PlasmaShell \
        org.kde.PlasmaShell.evaluateScript string:"$1" 2>&1
}

# What --then does after the first picture.
change_desktop() {
    local answer end
    if ! answer=$(evaluate "$then_script"); then
        echo "plasma-host: plasmashell refused the script: $answer"
        return 1
    fi
    if [ -z "$then_until" ]; then
        sleep 5
        magick import -window root "$then_picture"
        return
    fi
    end=$((SECONDS + 60))
    while magick import -window root "$then_picture" || return 1; do
        ! bash -c "$then_until" then-until "$then_picture" >/dev/null 2>&1 || return 0
        [ "$SECONDS" -lt "$end" ] || break
        sleep 1
    done
    echo "plasma-host: no picture after the script passed the command within 60 s"
}

# What runs on the display and the bus.
session() {
    if [ "$host" = desktop ]; then
        xrandr --setmonitor A 1280/300x720/200+0+0 screen
        xrandr --setmonitor B 1280/300x720/200+1280+0 none
        LD_PRELOAD="$EARTHLIVE_PLASMA_HOST/lib/liboutput-order.so" plasmashell --no-respawn >"$log" 2>&1 &
    else
        kscreenlocker_greet --testing >"$log" 2>&1 &
    fi
    local pid=$! end=$((SECONDS + seconds)) selected=false answer status=0
    trap 'end_host "$pid"; exit 143' INT TERM
    [ "$host" = desktop ] || selected=true
    while [ "$SECONDS" -lt "$end" ] && kill -0 "$pid" 2>/dev/null; do
        if ! "$selected"; then
            answer=$(evaluate "$script" || true)
            [[ "$answer" == *"screen 0;"* && "$answer" == *"screen 1;"* ]] && selected=true
        elif "$until_counted" &&
            [ "$(grep -ao 'earthlive-pacing app=[^ ]* screen=[^ ]*' "$log" | sort -u | wc -l)" -ge "$screens" ]; then
            break
        fi
        sleep 1
    done
    if ! "$selected"; then
        echo "plasma-host: plasmashell did not show two desktops"
        status=1
    fi
    magick import -window root "$picture" || status=1
    if "$selected" && [ -n "$then_script" ]; then
        change_desktop || status=1
    fi
    if kill -0 "$pid" 2>/dev/null; then
        end_host "$pid" || status=1
        echo "plasma-host: $host ended after ${SECONDS}s"
    else
        local host_status=0
        wait "$pid" || host_status=$?
        echo "plasma-host: $host ended by itself with status $host_status after ${SECONDS}s"
        status=1
    fi
    return "$status"
}
export -f end_host evaluate change_desktop session

xvfb-run --auto-display --wait=0 --server-args="-screen 0 ${size}x24 -noreset" \
    dbus-run-session --config-file="$EARTHLIVE_PLASMA_HOST/session.conf" -- bash -c session
