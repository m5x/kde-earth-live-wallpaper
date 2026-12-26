#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Download NASA's land-water mask of 2004 (MOD44W, from the Terra satellite's MODIS) through NASA GIBS, the
# image service of NASA's Earth data:
#
#     tools/water/fetch-gibs.sh <sources dir>
#
# Called by tools/build-water-map.sh. Input: the pins in tools/water/sources.sha256. Output: 32 PNG files
# <sources dir>/gibs/mod44w-2004-<column>-<row>.png, each a piece of 45°×45° with 10800×10800 pixels of 1/240°
# (nearest sample), opaque where the mask is water; column 0 begins at 180° W, row 0 at 90° N.
#
# The pieces are requested one after another. A piece that is already there with its pinned bytes is not
# requested. The service sometimes answers with an XML error or with other bytes; such an answer is dropped and
# the piece requested again after a pause. A piece that does not come with its pinned bytes in four attempts is
# named at the end with the SHA-256 of the last picture received, and the script fails; it never changes a pin.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."

pins=tools/water/sources.sha256
attempts=4
pause=20   # seconds between two attempts

fail() {
    echo "fetch-gibs: FAIL: $*" >&2
    exit 1
}

[ $# -eq 1 ] || fail "usage: tools/water/fetch-gibs.sh <sources dir>"
dir=$1
command -v curl >/dev/null || fail "curl not found; run in the shell .#water-map"
mkdir -p "$dir/gibs"

sha256() { sha256sum <"$1" | cut -d' ' -f1; }

missing=()
for row in 0 1 2 3; do
    for column in 0 1 2 3 4 5 6 7; do
        name=gibs/mod44w-2004-$column-$row.png
        file=$dir/$name
        pin=$(grep -F "  $name" "$pins" | cut -d' ' -f1) || fail "$pins has no pin for $name"
        if [ -f "$file" ] && [ "$(sha256 "$file")" = "$pin" ]; then
            continue
        fi
        rm -f "$file"

        north=$((90 - 45 * row))
        west=$((-180 + 45 * column))
        url="https://gibs.earthdata.nasa.gov/wms/epsg4326/best/wms.cgi?SERVICE=WMS&REQUEST=GetMap&VERSION=1.3.0"
        url+="&LAYERS=MODIS_Terra_L3_Land_Water_Mask&STYLES=&CRS=EPSG:4326"
        url+="&BBOX=$((north - 45)),$west,$north,$((west + 45))&WIDTH=10800&HEIGHT=10800"
        url+="&FORMAT=image/png&TRANSPARENT=TRUE&TIME=2004-01-01"

        received="no picture"
        for ((attempt = 1; attempt <= attempts; attempt++)); do
            [ "$attempt" -eq 1 ] || sleep "$pause"
            rm -f "$file.part"
            answer=$(curl -sS -m 300 -o "$file.part" -w 'HTTP %{http_code} %{content_type}' "$url") ||
                answer="request failed ($answer)"
            if [[ $answer == "HTTP 200 image/png"* ]]; then
                sum=$(sha256 "$file.part")
                if [ "$sum" = "$pin" ]; then
                    mv "$file.part" "$file"
                    echo "fetch-gibs: $name fetched"
                    break
                fi
                answer="other bytes, sha256 $sum"
                received="sha256 $sum"
            fi
            echo "fetch-gibs: $name, attempt $attempt of $attempts: $answer" >&2
        done
        rm -f "$file.part"
        [ -f "$file" ] || missing+=("$name: received $received, pinned sha256 $pin")
    done
done

if [ "${#missing[@]}" -gt 0 ]; then
    printf 'fetch-gibs: %s\n' "${missing[@]}" >&2
    fail "${#missing[@]} of 32 pieces did not come with their pinned bytes"
fi
echo "fetch-gibs: all 32 pieces have their pinned bytes"
