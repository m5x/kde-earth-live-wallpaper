#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Build the detail pack, NASA's full-resolution day and night maps as 36 tiles, from NASA's two pinned
# files. Run it by hand in the dev shell, never in the gate:
#
#     nix develop --command tools/build-detail-pack.sh
#
# Usage: tools/build-detail-pack.sh [--sources <dir>] [--no-archive] [<out-dir>]
#   --sources <dir>  take NASA's files from <dir> and download nothing; without it they come from
#                    .scratch/earth-maps/, shared with tools/build-earth-maps.sh, and a missing one is
#                    downloaded there
#   --no-archive     write the package folder only
#   <out-dir>        default .scratch/detail-pack/
#
# Both sources are checked against the SHA-256 values and pixel sizes pinned in
# tools/earth-map-sources.json before anything is written to <out-dir>. tools/detail-tiles.mjs then cuts
# and encodes the tiles, and tools/detail-pack.sh writes the folder, the archive and its .sha256. Every
# run gives the same bytes. It takes about 3 GB of memory. The flake output `detail-pack` runs this
# script with --sources and --no-archive. See docs/development.md "The detail pack" and docs/release.md.
set -euo pipefail

usage() {
    echo "usage: tools/build-detail-pack.sh [--sources <dir>] [--no-archive] [<out-dir>]" >&2
    exit 2
}

sources="" out_dir="" pack_options=()
while [ "$#" -gt 0 ]; do
    case "$1" in
        --sources)
            [ "$#" -ge 2 ] || usage
            sources=$(realpath -e "$2")
            shift
            ;;
        --no-archive) pack_options=(--no-archive) ;;
        -*) usage ;;
        *)
            [ -z "$out_dir" ] || usage
            out_dir=$(realpath -m "$1")
            ;;
    esac
    shift
done

cd "$(dirname "${BASH_SOURCE[0]}")/.."
out_dir=${out_dir:-$PWD/.scratch/detail-pack}

earth_maps_tool=build-detail-pack
. tools/earth-map-sources.sh

for tool in magick node xz; do
    command -v "$tool" >/dev/null || fail "$tool not found; run in the dev shell"
done

if [ -z "$sources" ]; then
    sources=$earth_maps_cache
    fetch_earth_maps "$sources"
fi
verify_earth_maps "$sources"
echo "build-detail-pack: NASA's two files are the pinned ones"

tiles="$out_dir/.tiles"
trap 'rm -rf "$tiles"' EXIT
rm -rf "$tiles"
mkdir -p "$tiles"
node tools/detail-tiles.mjs "$sources" "$tiles"
names=$(node --input-type=module -e 'import { tileNames } from "./tools/detail-tiles.mjs"; console.log(tileNames().join("\n"));')
(cd "$tiles" && xargs stat -c 'build-detail-pack: %-14n %8s bytes' <<<"$names")
echo "build-detail-pack: all tiles $(cd "$tiles" && xargs cat <<<"$names" | wc -c) bytes," \
    "sha256 in this order $(cd "$tiles" && xargs cat <<<"$names" | sha256sum | cut -d' ' -f1)"

tools/detail-pack.sh "${pack_options[@]}" "$tiles" "$out_dir"
echo "build-detail-pack: done"
