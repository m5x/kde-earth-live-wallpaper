#!/usr/bin/env bash
# The installed package loads in the real hosts of a wallpaper: plasmashell with two screens and the lock screen's
# greeter (tools/plasma-host.sh), which load main.qml. Fails unless every screen logs its frame-counter line and
# no other message in a host's log names a file of the package.
#
# It also reads the info line's place from the pictures of plasmashell, whose default panel is at the bottom of screen
# A: the line lies above the panel there, and 28 px above the edge of screen B, which has no panel. Then the running
# plasmashell moves the panel to the left edge and stops it floating, which Plasma signals in different ways: the line on
# A is as low as on B and begins 32 px to the right of the panel.
#
# Usage: tools/plasma-host-test.sh
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

files=plasma/wallpapers/io.github.m5x.earthlive/contents/

# The pictures show both screens, each 1280x720, B to the right of A. No window manager enlarges the panel's window, so it
# is drawn only about 145 px long, from the left or the top; its place and thickness are right. The line is white, the
# panel light, and the sky behind both black with stars, which fill at most 0.4 % of a row of the strip the line is
# read in; a row of the line's text fills 12 % or more.

# spans <picture> <width>x<height>+<x>+<y> rows|columns <least percent>: the first run of rows or columns of that part
# with at least so many percent of bright pixels, as "<first> <last>" in the picture's coordinates, or nothing.
spans() {
    local width height x y size position first='' last='' ended=false value
    IFS='x+' read -r width height x y <<<"$2"
    if [ "$3" = rows ]; then size="1x$height!" position=$y; else size="${width}x1!" position=$x; fi
    while read -r value; do
        if ! "$ended" && ((value * 100 >= $4 * 255)); then
            first=${first:-$position} last=$position
        elif [ -n "$first" ]; then
            ended=true
        fi
        position=$((position + 1))
    done < <(magick "$1" -crop "$2" +repage -colorspace Gray -threshold 35% -scale "$size" -depth 8 gray:- | od -An -v -tu1 -w1)
    [ -z "$first" ] || echo "$first $last"
}

# line_rows <picture> <x of the screen>: the rows of the line's text, right of a panel at the bottom as it is drawn.
line_rows() {
    spans "$1" "300x200+$(($2 + 170))+520" rows 5
}

# line_start <picture> <x of the screen> <first row> <last row>: the first column of the line's text.
line_start() {
    local columns
    columns=$(spans "$1" "300x$(($4 - $3 + 1))+$2+$3" columns 30)
    echo "${columns%% *}"
}

# The line on screen B is where it is without any panel: its letters end 41 px above the edge (28 px and the space below
# them in their line) and begin 32 px from the left.
check_line_without_panel() { # <picture>
    local first last start
    read -r first last <<<"$(line_rows "$1" 1280)"
    [ -n "$first" ] || { echo "no info line on screen B"; return 1; }
    start=$(line_start "$1" 1280 "$first" "$last")
    echo "the line on B: rows $first to $last, from column $((${start:-1280} - 1280))"
    ((last >= 677 && last <= 681 && start >= 1280 + 32 && start <= 1280 + 35)) ||
        { echo "the line on B is not 32 px from the left and 28 px above the bottom"; return 1; }
}

# The panel is read left of the line's text, which begins 32 px from the left: a row of its letters can be as bright as
# the panel. The strip begins right of the panel's rounded corner.
check_bottom_panel() { # <picture>
    local first last panel
    check_line_without_panel "$1" || return 1
    read -r first last <<<"$(line_rows "$1" 0)"
    [ -n "$first" ] || { echo "no info line on screen A"; return 1; }
    read -r panel _ <<<"$(spans "$1" 20x200+12+520 rows 50)"
    [ -n "$panel" ] || { echo "no panel at the bottom of screen A"; return 1; }
    echo "the line on A: rows $first to $last; the panel from row $panel"
    ((last < panel)) || { echo "the line on A is not above the panel"; return 1; }
}

check_left_panel() { # <picture>
    local first last start panel rows_b
    check_line_without_panel "$1" || return 1
    rows_b=$(line_rows "$1" 1280)
    read -r first last <<<"$(line_rows "$1" 0)"
    [ -n "$first" ] || { echo "no info line on screen A"; return 1; }
    read -r _ panel <<<"$(spans "$1" 160x100+0+20 columns 50)"
    [ -n "$panel" ] || { echo "no panel at the left of screen A"; return 1; }
    start=$(line_start "$1" 0 "$first" "$last")
    echo "the line on A: rows $first to $last, from column $start; the panel to column $panel"
    [ "$first $last" = "$rows_b" ] || { echo "the line on A is not as low as on B"; return 1; }
    ((start >= panel + 1 + 32 && start <= panel + 1 + 35)) ||
        { echo "the line on A is not 32 px to the right of the panel"; return 1; }
}
export -f spans line_rows line_start check_line_without_panel check_bottom_panel check_left_panel

# Both wait a minute for the frame counter, so they run side by side.
rm -rf build/plasma-host
mkdir -p build/plasma-host
pids=()
stop() {
    kill "${pids[@]}" 2>/dev/null || true
    wait "${pids[@]}" 2>/dev/null || true
}
trap 'stop; exit 143' INT TERM
for host in desktop lockscreen; do
    options=(--until-counted)
    [ "$host" = lockscreen ] || options+=(--then "panels()[0].location = 'left'; panels()[0].floating = false"
        --then-until 'check_left_panel "$1"')
    tools/plasma-host.sh "$host" "${options[@]}" 240 >"build/plasma-host/$host.run.log" 2>&1 &
    pids+=($!)
done
status=0
for pid in "${pids[@]}"; do
    wait "$pid" || status=1
done

expect() { # <host> <application> <screen>
    if ! grep -aqF "earthlive-pacing app=$2 screen=$3 " "build/plasma-host/$1.log"; then
        echo "plasma-host-test: FAIL: the wallpaper did not run in $2 on screen $3" >&2
        status=1
    fi
}
for host in desktop lockscreen; do
    cat "build/plasma-host/$host.run.log"
    touch "build/plasma-host/$host.log"
    if grep -aF "$files" "build/plasma-host/$host.log" | grep -avE '^info .*: earthlive-pacing '; then
        echo "plasma-host-test: FAIL: messages of the package in $host (above)" >&2
        status=1
    fi
    grep -a "earthlive-pacing " "build/plasma-host/$host.log" || true
done
expect desktop plasmashell A
expect desktop plasmashell B
expect lockscreen kscreenlocker_greet screen

expect_place() { # <check> <picture>
    local found
    if ! found=$("$1" "build/plasma-host/$2" 2>&1); then
        echo "plasma-host-test: FAIL: $2: the info line is not clear of the panel" >&2
        status=1
    fi
    printf '%s\n' "$found" | while read -r found; do echo "$2: $found"; done
}
expect_place check_bottom_panel desktop.png
expect_place check_left_panel desktop-then.png

if [ "$status" -ne 0 ]; then
    for host in desktop lockscreen; do
        echo "plasma-host-test: log of $host:" >&2
        cat "build/plasma-host/$host.log" >&2
    done
    exit 1
fi
echo "plasma-host-test: PASS"
