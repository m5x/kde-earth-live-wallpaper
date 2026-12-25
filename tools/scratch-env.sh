# Sourced helper: point HOME and the XDG base directories into a fresh scratch
# directory, so tools (Qt's pipeline cache, kpackagetool6, fontconfig) write only
# inside the build directory, and no run reads or writes the user's own state
# directory, where the installed wallpaper keeps the orbit of the ISS. XDG_DATA_DIRS keeps every directory (the default list when it is
# unset) but those that hold a detail pack, so that a pack installed on this system changes no
# test. A script that wants further data directories adds them after the call. Bash builtins and
# coreutils only: the release derivation uses this file too.
#
# Usage: . tools/scratch-env.sh; earthlive_scratch_env build/scratch/<name>

earthlive_scratch_env() {
    local dir
    dir="$(pwd)/$1"
    rm -rf "$dir"
    mkdir -p "$dir/home" "$dir/data" "$dir/config" "$dir/cache" "$dir/state" "$dir/runtime" "$dir/no-data"
    chmod 700 "$dir/runtime"
    export HOME="$dir/home"
    export XDG_DATA_HOME="$dir/data"
    export XDG_CONFIG_HOME="$dir/config"
    export XDG_CACHE_HOME="$dir/cache"
    export XDG_STATE_HOME="$dir/state"
    export XDG_RUNTIME_DIR="$dir/runtime"

    local entry kept="" entries
    IFS=: read -ra entries <<<"${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
    for entry in "${entries[@]}"; do
        if [ -n "$entry" ] && [ ! -e "$entry/kpackage/generic/io.github.m5x.earthlive.detail" ]; then
            kept+=${kept:+:}$entry
        fi
    done
    # An empty variable would mean the default list, so an empty directory stands for no directory.
    export XDG_DATA_DIRS="${kept:-$dir/no-data}"
}
