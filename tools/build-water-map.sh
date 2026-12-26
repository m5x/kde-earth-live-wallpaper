#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Produce the exact water map tools/water/water-2004.png: 21600×10800 grey values, each the share of 1/60° that
# is water. Run it by hand in the flake's shell water-map (Python with numpy, scipy, Pillow, GDAL and numba, and
# curl) with network access; Nix comes from the host:
#
#     nix develop .#water-map --command tools/build-water-map.sh
#
# The sources are NASA's land-water mask of 2004 (tools/water/fetch-gibs.sh), the river lines of Natural Earth
# and NASA's picture of October 2004 as the day tiles of the flake output detail-pack. All are verified against
# tools/water/sources.sha256 on every run. Three steps make the map: tools/water/mod.py joins the mask,
# rivers_keep.py chooses the waters that count, target.py corrects them by the picture.
#
# Downloads and intermediate files stay in the git-ignored folder .scratch/water-map/, about 4 GB; only the map is
# committed. A run gives the same bytes every time and says how the map differs from the one it replaces. The
# second step needs about 19 GB of memory. tools/build-textures.sh makes the shipped pictures from the map and
# tools/build-detail-pack.sh the water of the detail pack's night tiles; the latter pins the map's SHA-256. See
# docs/development.md "The exact water map" and CREDITS.md.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

scratch=.scratch/water-map
sources=$scratch/sources
intermediate=$scratch/intermediate
map=tools/water/water-2004.png
rivers=ne_10m_rivers_lake_centerlines.geojson
rivers_url=https://raw.githubusercontent.com/nvkelso/natural-earth-vector/v5.1.2/geojson/$rivers
tiles=share/kpackage/generic/io.github.m5x.earthlive.detail/contents/tiles-1

fail() {
    echo "build-water-map: FAIL: $*" >&2
    exit 1
}

[ -n "${EARTHLIVE_WATER_MAP_PYTHON:-}" ] && [ "$(command -v python3)" = "$EARTHLIVE_WATER_MAP_PYTHON/bin/python3" ] ||
    fail "run it as: nix develop .#water-map --command tools/build-water-map.sh"
command -v nix >/dev/null || fail "nix not found"

# --- Fetch and verify the pinned sources ----------------------------------------------
mkdir -p "$sources"
tools/water/fetch-gibs.sh "$sources"
if [ ! -f "$sources/$rivers" ]; then
    curl -sSfL -o "$sources/$rivers.part" "$rivers_url" || fail "cannot download $rivers_url"
    mv "$sources/$rivers.part" "$sources/$rivers"
fi
nix build .#detail-pack -o "$scratch/detail-pack"
ln -sfn "../detail-pack/$tiles" "$sources/day-tiles"
(cd "$sources" && sha256sum --check --strict --quiet) <tools/water/sources.sha256 ||
    fail "a source in $sources has not its pinned bytes"
echo "build-water-map: all sources have their pinned bytes"

# --- Make the map ---------------------------------------------------------------------
rm -rf "$intermediate"
mkdir -p "$intermediate"
# Python and numba write their caches beside the scripts unless told otherwise.
export PYTHONDONTWRITEBYTECODE=1 PYTHONNOUSERSITE=1 NUMBA_CACHE_DIR=$PWD/$intermediate/numba
unset PYTHONPATH
new=$scratch/water-2004.png
for step in mod.py rivers_keep.py "target.py $new"; do
    start=$SECONDS
    # shellcheck disable=SC2086 # the last step has an argument
    python3 tools/water/$step
    echo "build-water-map: ${step%% *} took $((SECONDS - start)) s"
done

# --- Compare it with the committed one, then replace that -----------------------------
if [ ! -f "$map" ]; then
    echo "build-water-map: there is no $map to compare with"
elif cmp -s "$new" "$map"; then
    echo "build-water-map: the map equals $map to the byte"
else
    python3 - "$map" "$new" <<'PY'
import sys
import numpy as np
from PIL import Image

Image.MAX_IMAGE_PIXELS = None
old, new = (np.asarray(Image.open(path)).astype(int) for path in sys.argv[1:])
if old.shape != new.shape:
    print(f"build-water-map: the map has {new.shape} rows and columns, the committed one {old.shape}")
else:
    difference = np.abs(new - old)
    print(f"build-water-map: {np.count_nonzero(difference)} texels differ from {sys.argv[1]}, "
          f"by at most {difference.max()} of 255")
PY
fi
cp "$new" "$map"
sum=$(sha256sum "$map" | cut -d' ' -f1)
printf 'build-water-map: %s %s bytes  sha256 %s\n' "$map" "$(stat -c %s "$map")" "$sum"
grep -qx "exact_map_sha256=$sum" tools/build-detail-pack.sh ||
    echo "build-water-map: now write this sha256 into exact_map_sha256 of tools/build-detail-pack.sh, which refuses the map until then"
