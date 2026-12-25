#!/usr/bin/env bash
# The installed package loads in the real hosts of a wallpaper: plasmashell with two screens and the lock screen's
# greeter (tools/plasma-host.sh), which load main.qml. Fails unless every screen logs its frame-counter line and
# no other message in a host's log names a file of the package.
#
# Usage: tools/plasma-host-test.sh
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

files=plasma/wallpapers/io.github.m5x.earthlive/contents/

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
    tools/plasma-host.sh "$host" --until-counted 240 >"build/plasma-host/$host.run.log" 2>&1 &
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

if [ "$status" -ne 0 ]; then
    for host in desktop lockscreen; do
        echo "plasma-host-test: log of $host:" >&2
        cat "build/plasma-host/$host.log" >&2
    done
    exit 1
fi
echo "plasma-host-test: PASS"
