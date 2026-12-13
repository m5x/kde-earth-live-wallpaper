#!/usr/bin/env bash
# Produce the shipped night-sky files from pinned sources: the star table, the figure-line
# table and the Milky Way map in package/contents/textures/, the label data and the table
# layout in package/contents/data/, and the generated names file
# package/contents/ui/SkyNames.qml. Run it in the dev shell (Node, ImageMagick) with network
# access; git and curl come from the host:
#
#     nix develop --command tools/build-sky.sh
#
# The sources are the Yale Bright Star Catalogue (Harvard TDC copy), d3-celestial and Earth
# Now's Milky Way textures at pinned commits (tools/sky-sources.sh). They are fetched into the
# git-ignored scratch directory .scratch/sky/ and verified against pinned SHA-256 values. The
# outputs are byte-identical on every run in the dev shell (another Node build may compress
# the PNGs differently); only the outputs are committed, never the downloads. See
# docs/development.md "Night-sky data" and CREDITS.md.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

sky_tool=build-sky
# shellcheck source=tools/sky-sources.sh
. tools/sky-sources.sh

command -v node >/dev/null || fail "node not found; run in the dev shell"
command -v magick >/dev/null || fail "magick (ImageMagick) not found; run in the dev shell"
command -v git >/dev/null || fail "git not found"
command -v curl >/dev/null || fail "curl not found"

start=$EPOCHSECONDS

# --- Fetch and verify the pinned sources --------------------------------------------
fetch_bsc5
fetch_d3c
fetch_earthnow web/textures/milkyway.jpg web/textures/milkyway-wide.jpg web/textures/milkyway-tint.jpg

dims() { magick identify -format '%wx%h' "$1"; }
for spec in milkyway.jpg:8192x1728 milkyway-wide.jpg:2048x1024 milkyway-tint.jpg:1024x512; do
    file=$sky_cache/earth-now/${spec%%:*}
    [ "$(dims "$file")" = "${spec#*:}" ] || fail "$file is $(dims "$file"), expected ${spec#*:}"
done

# --- Produce the shipped files ------------------------------------------------------
mapfile -t outputs < <(node tools/sky/build.mjs "$sky_cache" .)
[ "${#outputs[@]}" -eq 6 ] || fail "tools/sky/build.mjs wrote ${#outputs[@]} files, expected 6"

for file in "${outputs[@]}"; do
    printf 'build-sky: %-45s %10s bytes\n' "$file" "$(stat -c %s "$file")"
done
sha256sum "${outputs[@]}"
echo "build-sky: done ($((EPOCHSECONDS - start))s)"
