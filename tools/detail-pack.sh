#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Assemble the detail pack, a KPackage of its own (type KPackage/Generic), from a folder of tiles:
#
#     <out-dir>/<Id>/metadata.json                    a copy of tools/detail-pack/metadata.json
#     <out-dir>/<Id>/contents/tiles-1/<tile>.ktx      the 36 files named by tools/detail-tiles.mjs
#     <out-dir>/<Id>-<Version>.tar.xz                 the same with metadata.json at the archive root
#     <out-dir>/<Id>-<Version>.tar.xz.sha256          its SHA-256 for `sha256sum -c`
#
# Id and Version are those of the metadata. `kpackagetool6 --type KPackage/Generic --install` installs
# the archive or the folder.
#
# Usage: tools/detail-pack.sh [--no-archive] <tiles-dir> <out-dir>
#   --no-archive  write the folder only
#
# The files are prepared in <out-dir>/.stage/ and moved into place when all of them are finished. The
# archive is deterministic: sorted entries, owner 0, modes 0755/0644, mtime 0, and xz with one thread,
# because xz writes other bytes with several threads.
set -euo pipefail

archive=1
if [ "${1:-}" = --no-archive ]; then
    archive=0
    shift
fi
if [ "$#" -ne 2 ]; then
    echo "usage: tools/detail-pack.sh [--no-archive] <tiles-dir> <out-dir>" >&2
    exit 2
fi

tiles_dir=$(realpath -e "$1")
mkdir -p "$2"
out_dir=$(realpath -e "$2")

cd "$(dirname "${BASH_SOURCE[0]}")/.."

fail() {
    echo "detail-pack: FAIL: $*" >&2
    exit 1
}

read -r id version < <(node -p 'const m = JSON.parse(fs.readFileSync("tools/detail-pack/metadata.json", "utf8")).KPlugin;
    `${m.Id} ${m.Version}`') || fail "cannot read tools/detail-pack/metadata.json"
names=$(node --input-type=module -e 'import { tileNames } from "./tools/detail-tiles.mjs"; console.log(tileNames().join("\n"));')

stage="$out_dir/.stage"
trap 'rm -rf "$stage"' EXIT
rm -rf "$stage"
mkdir -p "$stage/$id/contents/tiles-1"
cp --no-preserve=mode tools/detail-pack/metadata.json "$stage/$id/"
while read -r name; do
    [ -f "$tiles_dir/$name" ] || fail "$tiles_dir lacks $name"
    cp --no-preserve=mode "$tiles_dir/$name" "$stage/$id/contents/tiles-1/"
done <<<"$names"
find "$stage/$id" -type d -exec chmod 0755 {} +
find "$stage/$id" -type f -exec chmod 0644 {} +

if [ "$archive" -eq 1 ]; then
    file="$id-$version.tar.xz"
    tar --sort=name --owner=0 --group=0 --numeric-owner --mtime=@0 --format=gnu \
        -C "$stage/$id" -cf - . | xz -9e -T1 >"$stage/$file"
    (cd "$stage" && sha256sum "$file" >"$file.sha256")
    mv "$stage/$file" "$stage/$file.sha256" "$out_dir/"
    echo "detail-pack: wrote $out_dir/$file and $file.sha256:"
    echo "detail-pack: $(stat -c %s "$out_dir/$file") bytes, sha256 $(cut -d' ' -f1 "$out_dir/$file.sha256")"
fi
rm -rf "${out_dir:?}/$id"
mv "$stage/$id" "$out_dir/"
echo "detail-pack: wrote $out_dir/$id"
