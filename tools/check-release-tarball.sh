#!/usr/bin/env bash
# Check a release tarball written by tools/release-tarball.sh against the built
# package it was made from: same files plus LICENSE and CREDITS.md, nothing from
# reference/, no GLSL sources, and kpackagetool6 installs, shows, upgrades (over the
# installed copy, as a user upgrading to a new release does) and removes it.
#
# Usage: tools/check-release-tarball.sh <tarball> <package-dir>
#
# `nix build .#release` runs this script as its install check; outside Nix, run it
# in the dev shell. kpackagetool6 works in a scratch HOME/XDG tree under
# build/scratch/release-check/.
set -euo pipefail

if [ "$#" -ne 2 ]; then
    echo "usage: tools/check-release-tarball.sh <tarball> <package-dir>" >&2
    exit 2
fi

tarball=$(realpath -e "$1")
package_dir=$(realpath -e "$2")

cd "$(dirname "${BASH_SOURCE[0]}")/.."

plugin_id=io.github.m5x.earthlive

fail() {
    echo "check-release-tarball: FAIL: $*" >&2
    exit 1
}

# File entries of the archive, without the leading ./ and without directories.
archive_files=$(tar -tzf "$tarball" | sed 's#^\./##' | grep -v -e '^$' -e '/$' | LC_ALL=C sort)
expected_files=$({
    (cd "$package_dir" && find . -type f -printf '%P\n')
    echo LICENSE
    echo CREDITS.md
} | LC_ALL=C sort)

if [ "$archive_files" != "$expected_files" ]; then
    echo "check-release-tarball: archive files differ from the package plus LICENSE and CREDITS.md:" >&2
    diff <(echo "$expected_files") <(echo "$archive_files") >&2 || true
    fail "unexpected archive contents"
fi

for file in metadata.json contents/ui/main.qml contents/ui/EarthView.qml LICENSE CREDITS.md; do
    grep -qxF "$file" <<<"$archive_files" || fail "archive lacks $file"
done
grep -qx 'contents/shaders/[^/]*\.qsb' <<<"$archive_files" ||
    fail "archive contains no contents/shaders/*.qsb"
if grep -q -e '^reference/' -e '/reference/' <<<"$archive_files"; then
    fail "archive contains files from reference/"
fi
if grep -q -e '\.frag$' -e '\.vert$' <<<"$archive_files"; then
    fail "archive contains GLSL sources"
fi
echo "check-release-tarball: archive holds the package, LICENSE and CREDITS.md"

. tools/scratch-env.sh
earthlive_scratch_env build/scratch/release-check

kpackagetool6 --type Plasma/Wallpaper --install "$tarball" ||
    fail "kpackagetool6 --install failed"
kpackagetool6 --type Plasma/Wallpaper --show "$plugin_id" ||
    fail "kpackagetool6 --show $plugin_id failed"
installed="$XDG_DATA_HOME/plasma/wallpapers/$plugin_id"
[ -f "$installed/metadata.json" ] || fail "installed package lacks metadata.json"
while IFS= read -r qsb; do
    [ -f "$installed/$qsb" ] || fail "installed package lacks $qsb"
done < <(grep '\.qsb$' <<<"$archive_files")
echo "check-release-tarball: kpackagetool6 installed $plugin_id"

version=$(node -e 'console.log(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")).KPlugin.Version)' \
    "$package_dir/metadata.json")
kpackagetool6 --type Plasma/Wallpaper --upgrade "$tarball" ||
    fail "kpackagetool6 --upgrade failed"
[ -f "$installed/metadata.json" ] || fail "upgraded package lacks metadata.json"
installed_version=$(node -e 'console.log(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")).KPlugin.Version)' \
    "$installed/metadata.json")
[ "$installed_version" = "$version" ] ||
    fail "upgraded package has version $installed_version, expected $version"
echo "check-release-tarball: kpackagetool6 upgraded $plugin_id to $version"

kpackagetool6 --type Plasma/Wallpaper --remove "$plugin_id" ||
    fail "kpackagetool6 --remove failed"
[ ! -e "$installed" ] || fail "kpackagetool6 --remove left $installed behind"
echo "check-release-tarball: kpackagetool6 removed $plugin_id"

echo "check-release-tarball: PASS"
