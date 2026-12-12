# Sourced helper: point HOME and the XDG base directories into a fresh scratch
# directory, so tools (Qt's pipeline cache, kpackagetool6, fontconfig) write only
# inside the build directory.
#
# Usage: . tools/scratch-env.sh; earthlive_scratch_env build/scratch/<name>

earthlive_scratch_env() {
    local dir
    dir="$(pwd)/$1"
    rm -rf "$dir"
    mkdir -p "$dir/home" "$dir/data" "$dir/config" "$dir/cache" "$dir/runtime"
    chmod 700 "$dir/runtime"
    export HOME="$dir/home"
    export XDG_DATA_HOME="$dir/data"
    export XDG_CONFIG_HOME="$dir/config"
    export XDG_CACHE_HOME="$dir/cache"
    export XDG_RUNTIME_DIR="$dir/runtime"
}
