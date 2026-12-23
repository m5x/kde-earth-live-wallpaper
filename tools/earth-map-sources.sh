# shellcheck shell=bash
# SPDX-License-Identifier: MIT
# The functions that fetch and verify NASA's day and night maps, whose names, URLs, SHA-256 values and
# pixel sizes are pinned in tools/earth-map-sources.json (the flake reads the same file). Sourced from
# the repository root by tools/build-earth-maps.sh and tools/build-detail-pack.sh; the caller sets
# earth_maps_tool to its own name for the messages. Needs Node.js, ImageMagick and, to download, curl.
# See docs/development.md "Textures".

# The git-ignored folder that both scripts download into.
earth_maps_cache=.scratch/earth-maps

fail() {
    echo "${earth_maps_tool:-earth-map-sources}: FAIL: $*" >&2
    exit 1
}

# The pinned sources, one line each: name, URL, pixel size, SHA-256.
earth_map_sources() {
    node -e 'for (const s of Object.values(JSON.parse(fs.readFileSync("tools/earth-map-sources.json", "utf8"))))
        console.log(s.name, s.url, `${s.width}x${s.height}`, s.sha256);'
}

# fetch_earth_maps <dir>: downloads each source that <dir> lacks, once.
fetch_earth_maps() {
    local dir=$1 list name url
    list=$(earth_map_sources) || fail "cannot read tools/earth-map-sources.json"
    mkdir -p "$dir"
    while read -r name url _; do
        if [ ! -f "$dir/$name" ]; then
            curl -sSfL -o "$dir/$name.part" "$url" || fail "cannot download $url"
            mv "$dir/$name.part" "$dir/$name"
        fi
    done <<<"$list"
}

# verify_earth_maps <dir>: fails unless <dir> holds both sources with their pinned SHA-256 and pixel size.
verify_earth_maps() {
    local dir=$1 list name url size sum got
    list=$(earth_map_sources) || fail "cannot read tools/earth-map-sources.json"
    while read -r name url size sum; do
        [ -f "$dir/$name" ] || fail "$name is missing in $dir"
        got=$(sha256sum <"$dir/$name" | cut -d' ' -f1)
        [ "$got" = "$sum" ] || fail "$name has sha256 $got, expected $sum"
        got=$(magick identify -format '%wx%h' "$dir/$name")
        [ "$got" = "$size" ] || fail "$name is $got, expected $size"
    done <<<"$list"
}
