# shellcheck shell=bash
# SPDX-License-Identifier: MIT
# The pinned sources of the night-sky data and the functions that fetch and verify them.
# Sourced from the repository root by tools/build-sky.sh and tools/sky-reference.sh; the
# caller sets sky_tool to its own name for the messages. Every download goes into the
# git-ignored cache .scratch/sky/ and is checked against its SHA-256 before use. See
# docs/development.md "Night-sky data" and CREDITS.md.

sky_cache=.scratch/sky

# Yale Bright Star Catalogue, 5th revised edition, Harvard TDC copy. The server's TLS
# certificate does not match its host name, so the download is plain HTTP; its integrity
# rests on the pinned SHA-256.
bsc5_url=http://tdc-www.harvard.edu/catalogs/bsc5.dat.gz
bsc5_sha256=0471ced07fc241e625613baa689b2fa5f4b59fd733f731003e57d2d436036cdb

# d3-celestial (Olaf Frohn, BSD 3-Clause).
d3c_url=https://github.com/ofrohn/d3-celestial
d3c_commit=7e720a3de062059d4c5400a379146a601d9010e0
declare -A d3c_sha256=(
    [data/constellations.lines.json]=294f66bef5d5cf50b1e17f16d2efa1d97a15131612c68dd935adef6e7373e13c
    [data/constellations.json]=ab4ae692027cbc042c0d6791a84456a65eb7c55656107fd00c58ff6e55d4d8b2
    [data/messier.json]=b576a9ef2ff1e3e81af49779c76ceecdf1e2f88b7bd7d21736fa9d590c9cb2b4
    [data/dsos.bright.json]=10a55eb314b74179cf0a457969a76177a609639efc364cc532b44d2e6ffffd45
    [LICENSE]=a8c79239001ad4bea243d1796b85084e1fc39309c5c5a663930a1b46320254c6
)
d3c_paths=(data/constellations.lines.json data/constellations.json data/messier.json data/dsos.bright.json LICENSE)

# Earth Now (Henning Sobota, MIT): the Milky Way textures and the shipped sky data used as
# the tests' reference.
earthnow_url=https://github.com/Hensobo/earth-now
earthnow_commit=3688d667ab5c31df7db08966ccb49c839b381006
declare -A earthnow_sha256=(
    [web/textures/milkyway.jpg]=97e708c863d7046a9e3709c76188ec9fef87f3c99d01eb9d8e9ac89abec869ef
    [web/textures/milkyway-wide.jpg]=2542bc51087cf541bfa6d8552e51339f27a0193b6a475118eea85c0eb22c01cb
    [web/textures/milkyway-tint.jpg]=a101782cfb12d40a96a6192b34914e141b31122c9b80eeca6b69d8eb7e3e7a7a
    [web/data/stars.bin]=117d272649ceb98994fa35ab543c8591e762cade2cbd901d1ad52cf395120a9c
    [web/data/sky.json]=ec5f2f93ff279df922265ae87369272aaf26808be15090a2237e5e7ac09c3c85
)

fail() {
    echo "${sky_tool:-sky}: FAIL: $*" >&2
    exit 1
}

# check <file> <sha256>: fails unless the file exists and has that SHA-256.
check() {
    local sum
    [ -f "$1" ] || fail "$1 is missing"
    sum=$(sha256sum "$1" | cut -d' ' -f1)
    [ "$sum" = "$2" ] || fail "$1 has sha256 $sum, expected $2"
}

# blobs <repo-dir> <url> <commit> <out-dir> <path>...: writes each path of the commit to
# <out-dir>/<basename>. The repository is a partial clone: the commit's trees are fetched
# once, and only the blobs read here.
blobs() {
    local repo=$1 url=$2 commit=$3 out=$4 path
    shift 4
    if [ ! -d "$repo/.git" ]; then
        git init -q "$repo"
        git -C "$repo" remote add origin "$url"
        git -C "$repo" config remote.origin.promisor true
        git -C "$repo" config remote.origin.partialclonefilter blob:none
    fi
    if ! git -C "$repo" cat-file -e "$commit^{commit}" 2>/dev/null; then
        git -C "$repo" fetch -q --depth 1 --filter=blob:none origin "$commit"
    fi
    mkdir -p "$out"
    for path in "$@"; do
        git -C "$repo" cat-file blob "$commit:$path" >"$out/$(basename "$path")"
    done
}

# fetch_bsc5: $sky_cache/bsc5.dat.gz, downloaded once and verified on every run.
fetch_bsc5() {
    mkdir -p "$sky_cache"
    if [ ! -f "$sky_cache/bsc5.dat.gz" ]; then
        curl -sSfL -o "$sky_cache/bsc5.dat.gz.part" "$bsc5_url"
        mv "$sky_cache/bsc5.dat.gz.part" "$sky_cache/bsc5.dat.gz"
    fi
    check "$sky_cache/bsc5.dat.gz" "$bsc5_sha256"
}

# fetch_d3c: the d3-celestial files into $sky_cache/d3c/, verified.
fetch_d3c() {
    local path
    blobs "$sky_cache/d3c-repo" "$d3c_url" "$d3c_commit" "$sky_cache/d3c" "${d3c_paths[@]}"
    for path in "${d3c_paths[@]}"; do
        check "$sky_cache/d3c/$(basename "$path")" "${d3c_sha256[$path]}"
    done
}

# fetch_earthnow <path>...: the named Earth Now files into $sky_cache/earth-now/, verified.
fetch_earthnow() {
    local path
    blobs "$sky_cache/earth-now-repo" "$earthnow_url" "$earthnow_commit" "$sky_cache/earth-now" "$@"
    for path in "$@"; do
        [ -n "${earthnow_sha256[$path]:-}" ] || fail "no pinned sha256 for Earth Now $path"
        check "$sky_cache/earth-now/$(basename "$path")" "${earthnow_sha256[$path]}"
    done
}
