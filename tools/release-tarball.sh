#!/usr/bin/env bash
# Assemble the release tarball: the built wallpaper package plus LICENSE and
# CREDITS.md, with metadata.json at the archive root, so that
# `kpackagetool6 --type Plasma/Wallpaper --install <tarball>` installs it.
# Writes <out-dir>/io.github.m5x.earthlive-<version>.tar.gz and its .sha256.
#
# Usage: tools/release-tarball.sh <package-dir> <license> <credits> <out-dir> <version>
#   <package-dir>  the built package (share/plasma/wallpapers/io.github.m5x.earthlive
#                  of the flake's default package)
#
# `nix build .#release` runs this script; it stages files in build/release-stage/.
# The archive is deterministic: sorted entries, owner 0, modes 0755/0644, mtime
# SOURCE_DATE_EPOCH (0 when unset), gzip without name or timestamp.
set -euo pipefail

if [ "$#" -ne 5 ]; then
    echo "usage: tools/release-tarball.sh <package-dir> <license> <credits> <out-dir> <version>" >&2
    exit 2
fi

package_dir=$(realpath -e "$1")
license=$(realpath -e "$2")
credits=$(realpath -e "$3")
mkdir -p "$4"
out_dir=$(realpath -e "$4")
version=$5

cd "$(dirname "${BASH_SOURCE[0]}")/.."

plugin_id=io.github.m5x.earthlive
name="$plugin_id-$version"

[ -f "$package_dir/metadata.json" ] || {
    echo "release-tarball: $package_dir has no metadata.json" >&2
    exit 1
}

stage=build/release-stage
rm -rf "$stage"
mkdir -p "$stage"
# --no-preserve=mode: store paths are read-only; the archive must not be.
cp -r --no-preserve=mode "$package_dir/." "$stage/"
cp --no-preserve=mode "$license" "$stage/LICENSE"
cp --no-preserve=mode "$credits" "$stage/CREDITS.md"
find "$stage" -type d -exec chmod 0755 {} +
find "$stage" -type f -exec chmod 0644 {} +

tar --sort=name --owner=0 --group=0 --numeric-owner \
    --mtime="@${SOURCE_DATE_EPOCH:-0}" --format=gnu \
    -C "$stage" -cf - . | gzip -9n >"$out_dir/$name.tar.gz"
(cd "$out_dir" && sha256sum "$name.tar.gz" >"$name.tar.gz.sha256")

echo "release-tarball: wrote $out_dir/$name.tar.gz and $name.tar.gz.sha256"
