#!/usr/bin/env bash
# Measures the cost of the desktop (plasmashell) and, while the session is locked, of the
# lock screen (kscreenlocker_greet) for one scenario, and prints one Markdown table.
# See docs/measurement.md for the scenarios and what each row means.
#
# Usage: tools/measure.sh [--delay S] <scenario-label> <seconds>
#   --delay S  wait S seconds before measuring (time to lock the screen, turn the
#              screens off or maximize a window).
#
# Samples once per second, timed from the start of the run, so that a run of N seconds lasts
# about N seconds however long a sample takes. Every source that a machine lacks prints "n/a":
# - CPU % and PSS of plasmashell and kscreenlocker_greet: /proc/<pid>/stat (utime +
#   stime) and /proc/<pid>/smaps_rollup; 100 % is one core;
# - the kernel refuses the lock screen's smaps_rollup and fdinfo to its own user: these two rows
#   then name the reason, and a run as root, which finds the processes of every user, fills them;
# - AMD GPU busy % and power: /sys/class/drm/card<N>/device/gpu_busy_percent and
#   .../device/hwmon/hwmon*/power1_average (or power1_input), microwatts;
# - NVIDIA GPU busy % and power: nvidia-smi --query-gpu=utilization.gpu,power.draw;
# - GPU memory per process: DRM fdinfo (drm-memory-vram, or drm-resident-vram, summed
#   per drm-client-id) and nvidia-smi -q -d PIDS;
# - frames per minute per instance: the earthlive-pacing lines of Earth Live's debug
#   frame counter in the user journal (journalctl --user), their mean, and the frames
#   counted during the run, the sum of their fpm values (one line per one-minute period);
# - GPU frame time and longest frame per window of the Qt Quick scene graph: the lines that
#   Qt writes to the same journal while plasmashell runs with
#   QT_LOGGING_RULES=qt.scenegraph.time.renderloop=true (the time the render thread spent on
#   each frame, whose largest value is the row "longest frame ms") and also with
#   QSG_RHI_PROFILE=1 (the GPU's own time of a frame, row "GPU frame time ms").
#
# EARTHLIVE_MEASURE_PROC and EARTHLIVE_MEASURE_SYS replace /proc and /sys (used by the
# gate's tests with fixture trees); nvidia-smi and journalctl are taken from PATH.
set -euo pipefail

PROC=${EARTHLIVE_MEASURE_PROC:-/proc}
SYS=${EARTHLIVE_MEASURE_SYS:-/sys}
NA="n/a"

usage() {
    echo "usage: tools/measure.sh [--delay S] <scenario-label> <seconds>" >&2
    exit 2
}

delay=0
if [ "${1:-}" = "--delay" ]; then
    [ $# -ge 2 ] || usage
    delay=$2
    shift 2
fi
[ $# -eq 2 ] || usage
label=$1
seconds=$2
[[ "$seconds" =~ ^[1-9][0-9]*$ ]] || usage
[[ "$delay" =~ ^[0-9]+$ ]] || usage

clk_tck=$(getconf CLK_TCK 2>/dev/null || true)
[[ "$clk_tck" =~ ^[1-9][0-9]*$ ]] || clk_tck=100 # USER_HZ on Linux

have() {
    command -v "$1" >/dev/null 2>&1
}

now_ns() {
    date +%s%N
}

# PID of the newest process of the current user, or for root of any user, that runs the program
# $1, or nothing; the newest is the one with the highest PID. The kernel keeps at most 15
# characters of a program's name in comm (TASK_COMM_LEN, proc(5)), so kscreenlocker_greet appears
# as kscreenlocker_g; nixpkgs wraps programs as .<name>-wrapped, so on NixOS the two are
# .plasmashell-wr and .kscreenlocker_. The latter is also the name of the greeter's helpers, two
# kscreenlocker_worker processes, so a process with a wrapped name counts only when the first word
# of its command line names the program too. Only shell built-ins read /proc here, because a
# program started for each process would take longer than the second between two samples.
find_pid() {
    local name=${1:0:15} wrapped=".$1-wrapped" dir pid comm program found=""
    wrapped=${wrapped:0:15}
    for dir in "$PROC"/[0-9]*; do
        # A process can end before its comm or its command line is read.
        { IFS= read -r comm <"$dir/comm"; } 2>/dev/null || continue
        [ "$comm" = "$name" ] || [ "$comm" = "$wrapped" ] || continue
        [ -O "$dir" ] || [ "$EUID" -eq 0 ] || continue
        if [ "$comm" = "$wrapped" ]; then
            program=""
            { IFS= read -r -d '' program <"$dir/cmdline"; } 2>/dev/null || true
            program=${program##*/}
            [ "$program" = "$1" ] || [ "$program" = ".$1-wrapped" ] || continue
        fi
        pid=${dir##*/}
        if [ "$pid" -gt "${found:-0}" ]; then found=$pid; fi
    done
    echo "$found"
}

# utime + stime of a PID in clock ticks, or nothing. The fields follow the last ')',
# because the command name may contain spaces or parentheses.
cpu_ticks() {
    local stat
    stat=$(cat "$PROC/$1/stat" 2>/dev/null || true)
    [ -n "$stat" ] || return 0
    awk '{ i = index($0, ") "); rest = substr($0, i + 2); n = split(rest, f, " "); if (n >= 13) print f[12] + f[13] }' <<<"$stat"
}

# Proportional set size in MiB, or n/a.
pss_mib() {
    local kib
    kib=$(awk '/^Pss:/ { print $2; exit }' "$PROC/$1/smaps_rollup" 2>/dev/null || true)
    if [ -n "$kib" ]; then awk -v k="$kib" 'BEGIN { printf "%.1f", k / 1024 }'; else echo "$NA"; fi
}

# VRAM of a PID from DRM fdinfo in MiB (summed per drm-client-id), or n/a.
drm_vram_mib() {
    local dir=$PROC/$1/fdinfo
    [ -d "$dir" ] || { echo "$NA"; return; }
    local files=("$dir"/*)
    [ -e "${files[0]}" ] || { echo "$NA"; return; }
    awk '
        function mib(v, u) { return u == "MiB" ? v : (u == "GiB" ? v * 1024 : v / 1024) }
        # Adds the previous file (one open DRM file) once per client id.
        function flush() {
            if (client != "" && !(client in seen) && (legacy != "" || resident != "")) {
                seen[client] = 1; found = 1
                total += legacy != "" ? legacy : resident
            }
            client = ""; legacy = ""; resident = ""
        }
        FNR == 1 { flush() }
        $1 == "drm-client-id:" { client = $2 }
        $1 == "drm-memory-vram:" { legacy = mib($2, $3) }
        $1 == "drm-resident-vram:" { resident = mib($2, $3) }
        END { flush(); if (found) printf "%.1f", total; else print "n/a" }
    ' "${files[@]}" 2>/dev/null || echo "$NA"
}

# Whether the file or directory $1 is there but may not be opened. Only the attempt tells: the mode
# of smaps_rollup allows everyone to read it, and the kernel refuses when it is opened. The error's
# text tells a refusal from a process that has ended.
refused() {
    local error
    error=$(LC_ALL=C; { true <"$1"; } 2>&1) && return 1
    [[ "$error" == *"Permission denied" ]]
}

# GPU memory of a PID as listed by nvidia-smi -q -d PIDS, or n/a.
nvidia_mem() {
    have nvidia-smi || { echo "$NA"; return; }
    local out
    out=$(nvidia-smi -q -d PIDS 2>/dev/null || true)
    awk -v pid="$1" '
        /Process ID/ { split($0, a, ":"); gsub(/ /, "", a[2]); match_pid = (a[2] == pid) }
        match_pid && /Used GPU Memory/ { split($0, a, ":"); gsub(/^ +| +$/, "", a[2]); print a[2]; found = 1; exit }
        END { if (!found) print "n/a" }
    ' <<<"$out"
}

# AMD cards: device directories with gpu_busy_percent.
amd_cards=()
for dev in "$SYS"/class/drm/card*/device; do
    [[ "$dev" =~ /card[0-9]+/device$ ]] || continue
    [ -r "$dev/gpu_busy_percent" ] && amd_cards+=("$dev")
done

amd_power_file() {
    local f
    for f in "$1"/hwmon/hwmon*/power1_average "$1"/hwmon/hwmon*/power1_input; do
        [ -r "$f" ] && { echo "$f"; return; }
    done
}

[ "$delay" -gt 0 ] && sleep "$delay"

# --- Sampling ------------------------------------------------------------------------

names=(plasmashell kscreenlocker_greet)
declare -A first_ticks first_ns last_ticks last_ns samples pids
declare -A busy_sum busy_n power_sum power_n
nv_busy_sum=() nv_busy_n=() nv_power_sum=() nv_power_n=()

# Waits until $1 seconds after start_ns, at most 1 s, so that a clock set back during the
# run cannot stop it. Integers only: bash writes and reads fractions with the locale's
# decimal separator.
wait_until() {
    local ms=$(($1 * 1000 - ($(now_ns) - start_ns) / 1000000))
    if [ "$ms" -gt 1000 ]; then ms=1000; fi
    if [ "$ms" -gt 0 ]; then sleep "$((ms / 1000)).$(printf '%03d' "$((ms % 1000))")"; fi
}

start_epoch=$(date +%s)
start_ns=$(now_ns)
for ((i = 0; i <= seconds; i++)); do
    if [ "$i" -gt 0 ]; then wait_until "$i"; fi
    for name in "${names[@]}"; do
        pid=$(find_pid "$name")
        [ -n "$pid" ] || continue
        ticks=$(cpu_ticks "$pid")
        [ -n "$ticks" ] || continue
        t=$(now_ns)
        if [ -z "${first_ticks[$name]:-}" ] || [ "${pids[$name]}" != "$pid" ]; then
            first_ticks[$name]=$ticks
            first_ns[$name]=$t
            samples[$name]=0
        fi
        pids[$name]=$pid
        last_ticks[$name]=$ticks
        last_ns[$name]=$t
        samples[$name]=$((${samples[$name]} + 1))
    done
    for dev in "${amd_cards[@]}"; do
        busy=$(cat "$dev/gpu_busy_percent" 2>/dev/null || true)
        if [[ "$busy" =~ ^[0-9]+$ ]]; then
            busy_sum[$dev]=$((${busy_sum[$dev]:-0} + busy))
            busy_n[$dev]=$((${busy_n[$dev]:-0} + 1))
        fi
        pf=$(amd_power_file "$dev")
        if [ -n "$pf" ]; then
            uw=$(cat "$pf" 2>/dev/null || true)
            if [[ "$uw" =~ ^[0-9]+$ ]]; then
                power_sum[$dev]=$((${power_sum[$dev]:-0} + uw))
                power_n[$dev]=$((${power_n[$dev]:-0} + 1))
            fi
        fi
    done
    if have nvidia-smi; then
        gpu=0
        while IFS=, read -r util power; do
            util=${util// /}
            power=${power// /}
            if [[ "$util" =~ ^[0-9.]+$ ]]; then
                nv_busy_sum[gpu]=$(awk -v a="${nv_busy_sum[gpu]:-0}" -v b="$util" 'BEGIN { print a + b }')
                nv_busy_n[gpu]=$((${nv_busy_n[gpu]:-0} + 1))
            fi
            if [[ "$power" =~ ^[0-9.]+$ ]]; then
                nv_power_sum[gpu]=$(awk -v a="${nv_power_sum[gpu]:-0}" -v b="$power" 'BEGIN { print a + b }')
                nv_power_n[gpu]=$((${nv_power_n[gpu]:-0} + 1))
            fi
            gpu=$((gpu + 1))
        done < <(nvidia-smi --query-gpu=utilization.gpu,power.draw --format=csv,noheader,nounits 2>/dev/null || true)
    fi
done
end_epoch=$(date +%s)

# --- Table ---------------------------------------------------------------------------

row() {
    printf '| %s | %s | %s |\n' "$1" "$2" "$3"
}

# Row of the metric $1 with the value $2 that was read from /proc/$3; its source is $4, or the
# reason when the kernel refused the file.
proc_row() {
    if [ "$2" = "$NA" ] && refused "$PROC/$3"; then
        row "$1" "$NA" "/proc/$3: permission denied, readable as root"
    else
        row "$1" "$2" "$4"
    fi
}

echo "## $label ($seconds s)"
echo
echo "| metric | value | source |"
echo "|---|---|---|"

for name in "${names[@]}"; do
    if [ -n "${pids[$name]:-}" ]; then
        pid=${pids[$name]}
        n=${samples[$name]}
        if [ "$n" -ge 2 ]; then
            cpu=$(awk -v d="$((${last_ticks[$name]} - ${first_ticks[$name]}))" -v hz="$clk_tck" \
                -v ns="$((${last_ns[$name]} - ${first_ns[$name]}))" 'BEGIN { printf "%.2f", (ns > 0 ? d / hz / (ns / 1e9) * 100 : 0) }')
            note="/proc/$pid/stat, $((n - 1)) s"
            [ "$n" -lt $((seconds + 1)) ] && note="$note (the process ran for part of the run)"
            row "$name CPU %" "$cpu" "$note"
        else
            row "$name CPU %" "$NA" "/proc/$pid/stat (fewer than two samples)"
        fi
        proc_row "$name PSS MiB" "$(pss_mib "$pid")" "$pid/smaps_rollup" "/proc/$pid/smaps_rollup"
        proc_row "$name GPU memory MiB (AMD)" "$(drm_vram_mib "$pid")" "$pid/fdinfo" "/proc/$pid/fdinfo drm-memory-vram"
        row "$name GPU memory (NVIDIA)" "$(nvidia_mem "$pid")" "nvidia-smi -q -d PIDS"
    else
        row "$name CPU %" "$NA" "no $name process of this user"
        row "$name PSS MiB" "$NA" "no $name process of this user"
        row "$name GPU memory MiB (AMD)" "$NA" "no $name process of this user"
        row "$name GPU memory (NVIDIA)" "$NA" "no $name process of this user"
    fi
done

if [ "${#amd_cards[@]}" -eq 0 ]; then
    row "AMD GPU busy %" "$NA" "no gpu_busy_percent under $SYS/class/drm"
    row "AMD GPU power W" "$NA" "no gpu_busy_percent under $SYS/class/drm"
fi
for dev in "${amd_cards[@]}"; do
    card=$(basename "$(dirname "$dev")")
    if [ "${busy_n[$dev]:-0}" -gt 0 ]; then
        row "AMD GPU busy % ($card)" "$(awk -v s="${busy_sum[$dev]}" -v n="${busy_n[$dev]}" 'BEGIN { printf "%.1f", s / n }')" \
            "$card/device/gpu_busy_percent, mean of ${busy_n[$dev]}"
    else
        row "AMD GPU busy % ($card)" "$NA" "$card/device/gpu_busy_percent unreadable"
    fi
    if [ "${power_n[$dev]:-0}" -gt 0 ]; then
        row "AMD GPU power W ($card)" "$(awk -v s="${power_sum[$dev]}" -v n="${power_n[$dev]}" 'BEGIN { printf "%.2f", s / n / 1e6 }')" \
            "$card/device/hwmon power1_average or power1_input, mean of ${power_n[$dev]}"
    else
        row "AMD GPU power W ($card)" "$NA" "$card/device/hwmon has no power1_average or power1_input"
    fi
done

if [ "${#nv_busy_n[@]}" -eq 0 ] && [ "${#nv_power_n[@]}" -eq 0 ]; then
    row "NVIDIA GPU busy %" "$NA" "nvidia-smi missing or without data"
    row "NVIDIA GPU power W" "$NA" "nvidia-smi missing or without data"
else
    for gpu in "${!nv_busy_n[@]}"; do
        row "NVIDIA GPU busy % (gpu $gpu)" "$(awk -v s="${nv_busy_sum[gpu]}" -v n="${nv_busy_n[gpu]}" 'BEGIN { printf "%.1f", s / n }')" \
            "nvidia-smi utilization.gpu, mean of ${nv_busy_n[gpu]}"
    done
    for gpu in "${!nv_power_n[@]}"; do
        row "NVIDIA GPU power W (gpu $gpu)" "$(awk -v s="${nv_power_sum[gpu]}" -v n="${nv_power_n[gpu]}" 'BEGIN { printf "%.2f", s / n }')" \
            "nvidia-smi power.draw, mean of ${nv_power_n[gpu]}"
    done
fi

fpm_rows=""
if have journalctl; then
    fpm_rows=$(journalctl --user --since "@$start_epoch" --until "@$end_epoch" -o cat 2>/dev/null |
        awk '
            /earthlive-pacing/ {
                app = "-"; screen = "-"; fpm = ""
                for (i = 1; i <= NF; i++) {
                    if ($i ~ /^app=/) app = substr($i, 5)
                    else if ($i ~ /^screen=/) screen = substr($i, 8)
                    else if ($i ~ /^fpm=/) fpm = substr($i, 5)
                }
                if (fpm ~ /^[0-9.]+$/) { key = app " " screen; sum[key] += fpm; n[key]++ }
            }
            END { for (k in n) { split(k, p, " "); printf "%s\t%s\t%.2f\t%d\t%.1f\n", p[1], p[2], sum[k] / n[k], n[k], sum[k] } }
        ' | sort || true)
fi
if [ -n "$fpm_rows" ]; then
    while IFS=$'\t' read -r app screen fpm count total; do
        row "frames per minute (app=$app screen=$screen)" "$fpm" "journal earthlive-pacing, mean of $count"
        row "frames counted (app=$app screen=$screen)" "$total" "journal earthlive-pacing, sum of $count one-minute periods"
    done <<<"$fpm_rows"
else
    row "frames per minute" "$NA" "no earthlive-pacing line in the user journal during the run"
fi

# One line per window and kind: "gpu", window, mean, largest value, frames, or "longest", window, largest value, frames.
# A line that is cut off or has no number where Qt writes one is skipped.
frame_rows=""
if have journalctl; then
    frame_rows=$(journalctl --user --since "@$start_epoch" --until "@$end_epoch" -o cat 2>/dev/null |
        awk '
            # The number between the texts before and after it, or nothing.
            function number(before, after,    i, rest) {
                i = index($0, before)
                if (!i) return ""
                rest = substr($0, i + length(before))
                i = index(rest, after)
                rest = i ? substr(rest, 1, i - 1) : ""
                return rest ~ /^[0-9]+([.][0-9]+)?$/ ? rest : ""
            }
            !match($0, /[[]window 0x[0-9a-f]+[]]/) { next }
            { w = substr($0, RSTART + 8, RLENGTH - 9) }
            (v = number("last retrieved GPU frame time was ", " ms")) != "" {
                gpu_sum[w] += v; gpu_n[w]++; if (v + 0 > gpu_max[w] + 0) gpu_max[w] = v
            }
            (v = number("frame rendered in ", "ms")) != "" {
                n[w]++; if (v + 0 > max[w] + 0) max[w] = v
            }
            END {
                for (w in gpu_n) printf "gpu\t%s\t%.2f\t%.2f\t%d\n", w, gpu_sum[w] / gpu_n[w], gpu_max[w], gpu_n[w]
                for (w in n) printf "longest\t%s\t%d\t%d\n", w, max[w], n[w]
            }
        ' | sort || true)
fi
gpu_time=false frame_time=false
while IFS=$'\t' read -r kind window a b c; do
    case "$kind" in
        gpu)
            gpu_time=true
            row "GPU frame time ms (window $window)" "mean $a, largest $b" "journal qt.scenegraph.time.renderloop, $c frames"
            ;;
        longest)
            frame_time=true
            row "longest frame ms (window $window)" "$a" "journal qt.scenegraph.time.renderloop, largest of $b frames"
            ;;
    esac
done <<<"$frame_rows"
"$gpu_time" ||
    row "GPU frame time ms" "$NA" "no such line in the user journal during the run (needs QSG_RHI_PROFILE=1 and the rule of the next row)"
"$frame_time" ||
    row "longest frame ms" "$NA" "no such line in the user journal during the run (needs QT_LOGGING_RULES=qt.scenegraph.time.renderloop=true)"
