#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Check an archive of the detail pack written by tools/detail-pack.sh: its .sha256, its contents and
# tiles, that the wallpaper would find the pack once kpackagetool6 has installed it, that upgrading,
# removing and reinstalling the wallpaper leaves it in place, that it can be upgraded and removed, and
# that the unpacked folder is found in a system data directory, where the flake output `detail-pack`
# puts it.
#
# Usage: tools/check-detail-pack.sh <archive> [<day side> <night side>]
#   <day side> <night side>  texels a side of the tiles, for a pack of generated tiles. Without them the archive
#                            is the real pack: its tiles have 3608 and 2256 texels a side, the tiles and the
#                            archive have the SHA-256 values below, tests/pack/ground.test.mjs finds the colour of
#                            the sea beside 180° in the Arctic, and tests/pack/water.test.mjs finds water and land
#                            where they are
#
# Run it in the dev shell, after tools/build.sh: it reads build/package. The gate runs it on a small pack
# (tools/detail-pack-test.sh). kpackagetool6 works in a scratch HOME/XDG tree under
# build/scratch/detail-pack-check/.
set -euo pipefail

if [ "$#" -ne 1 ] && [ "$#" -ne 3 ]; then
    echo "usage: tools/check-detail-pack.sh <archive> [<day side> <night side>]" >&2
    exit 2
fi

archive=$(realpath -e "$1")
real=$(($# == 1))
day_side=${2:-3608}
night_side=${3:-2256}

cd "$(dirname "${BASH_SOURCE[0]}")/.."

plugin_id=io.github.m5x.earthlive
pack_id=io.github.m5x.earthlive.detail
file=${archive##*/}

# The real pack's SHA-256: all 36 tiles in the order of tileNames() in tools/detail-tiles.mjs, and the archive.
tiles_sha256=a9aee5a3c91161770761e266a28e60830013f6a5179a8c6fd22c7783e511b143
archive_sha256=44c2f9feb1401487368bca058f5c0bc3e7e99490d29626f69d61ceafca35f2db

fail() {
    echo "check-detail-pack: FAIL: $*" >&2
    exit 1
}

[ -f build/package/metadata.json ] || fail "build/package is missing; run tools/build.sh"

. tools/scratch-env.sh
earthlive_scratch_env build/scratch/detail-pack-check
scratch=$PWD/build/scratch/detail-pack-check
# No system data directory at first, so that a pack installed on this system is not found.
export XDG_DATA_DIRS="$scratch/none"

# --- The archive ----------------------------------------------------------------------
[ -f "$archive.sha256" ] || fail "$file.sha256 is missing"
[ "$(cut -d' ' -f3 "$archive.sha256")" = "$file" ] || fail "$file.sha256 does not name $file"
(cd "$(dirname "$archive")" && sha256sum -c "$file.sha256") || fail "$file does not match its .sha256"

unpacked="$scratch/system/share/kpackage/generic/$pack_id"
mkdir -p "$unpacked"
tar -xJf "$archive" -C "$unpacked"
others=$(cd "$unpacked" && find . -mindepth 1 -not -type d -not -path './contents/tiles-1/*' -printf '%P\n')
[ "$others" = metadata.json ] || fail "beside the tiles the archive holds: $others"
metadata=$(node -p 'const m = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
    `${m.KPackageStructure} ${m.KPlugin.Id} ${m.KPlugin.Id}-${m.KPlugin.Version}.tar.xz`' "$unpacked/metadata.json")
[ "$metadata" = "KPackage/Generic $pack_id $file" ] || fail "$file has the metadata $metadata"
node tools/check-detail-tiles.mjs "$unpacked/contents/tiles-1" "$day_side" "$night_side" || fail "wrong tiles"

# same_hash <what> <got> <expected>
same_hash() {
    echo "check-detail-pack: $1: sha256 $2"
    [ "$2" = "$3" ] || fail "$1 should have sha256 $3; docs/release.md \"The detail pack\" says what to do"
}

if [ "$real" -eq 1 ]; then
    names=$(node --input-type=module -e 'import { tileNames } from "./tools/detail-tiles.mjs"; console.log(tileNames().join("\n"));')
    same_hash "all tiles" "$(cd "$unpacked/contents/tiles-1" && xargs cat <<<"$names" | sha256sum | cut -d' ' -f1)" "$tiles_sha256"
    same_hash "$file" "$(sha256sum <"$archive" | cut -d' ' -f1)" "$archive_sha256"
    export EARTHLIVE_DETAIL_TILES="$unpacked/contents/tiles-1"
    node --test tests/pack/ground.test.mjs || fail "a stripe beside 180° in the day tiles"
    node --test tests/pack/water.test.mjs || fail "wrong water in the night tiles"
fi
echo "check-detail-pack: the archive holds the metadata and the tiles"

# --- Installing, finding and removing it ----------------------------------------------
pack() { kpackagetool6 --type KPackage/Generic "$@" || fail "kpackagetool6 $1 of the pack failed"; }
plugin() { kpackagetool6 --type Plasma/Wallpaper "$@" || fail "kpackagetool6 $1 of the wallpaper failed"; }

# expect <function> <when>: runs that function of tests/pack/tst_detailpack.qml.
expect() {
    local log="$scratch/lookup.log"
    if ! QT_QPA_PLATFORM=offscreen qmltestrunner -input tests/pack/tst_detailpack.qml "DetailPack::$1" >"$log" 2>&1 ||
        ! grep -qF "DetailPack::$1()" <(grep '^PASS ' "$log"); then
        cat "$log" >&2
        fail "$2: $1 did not pass"
    fi
    echo "check-detail-pack: $2: $1"
}

expect test_absent "before the installation"
plugin --install build/package
pack --install "$archive"
listed=$(pack --list)
grep -qx "$pack_id" <<<"$listed" || fail "kpackagetool6 --list does not show $pack_id"
pack --show "$pack_id"
expect test_foundForTheUser "after the installation"
plugin --upgrade build/package
expect test_foundForTheUser "after an upgrade of the wallpaper"
plugin --remove "$plugin_id"
plugin --install build/package
expect test_foundForTheUser "after removing and installing the wallpaper"
pack --upgrade "$archive"
expect test_foundForTheUser "after an upgrade of the pack"
pack --remove "$pack_id"
[ ! -e "$XDG_DATA_HOME/kpackage/generic/$pack_id" ] || fail "kpackagetool6 --remove left the pack's folder behind"
expect test_absent "after the removal"
[ -f "$XDG_DATA_HOME/plasma/wallpapers/$plugin_id/metadata.json" ] || fail "the wallpaper went with the pack"
export XDG_DATA_DIRS="$scratch/system/share"
expect test_foundInTheSystem "in a system data directory"

echo "check-detail-pack: PASS"
