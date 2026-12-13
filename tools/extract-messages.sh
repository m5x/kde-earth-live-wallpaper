#!/usr/bin/env bash
# Writes the translation template of the package: every message passed to a KDE i18n function
# (tr.i18n, tr.i18nc, tr.i18np, tr.i18ncp and their d/x variants, called on a KI18nContext) in the
# package's QML and JavaScript files, as build/i18n/plasma_wallpaper_io.github.m5x.earthlive.pot.
# xgettext's JavaScript parser reads the QML files too; the keywords match the qualified calls.
# Translating the template and installing the compiled catalog is described in
# docs/development.md "Translations".
#
# Usage: tools/extract-messages.sh [output.pot]
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

domain=plasma_wallpaper_io.github.m5x.earthlive
out=${1:-build/i18n/$domain.pot}
mkdir -p "$(dirname "$out")"

mapfile -d '' sources < <(find package \( -name '*.qml' -o -name '*.mjs' \) -type f -not -path 'package/contents/data/*' -print0 | sort -z)
[ "${#sources[@]}" -gt 0 ] || { echo "extract-messages: no sources under package/" >&2; exit 1; }

xgettext --language=JavaScript --from-code=UTF-8 --sort-by-file \
    --package-name="Earth Live" \
    --msgid-bugs-address=https://github.com/m5x/kde-earth-live-wallpaper/issues \
    -ki18n:1 -ki18nc:1c,2 -ki18np:1,2 -ki18ncp:1c,2,3 \
    -ki18nd:2 -ki18ndc:2c,3 -ki18ndp:2,3 -ki18ndcp:2c,3,4 \
    -kxi18n:1 -kxi18nc:1c,2 -kxi18np:1,2 -kxi18ncp:1c,2,3 \
    -o "$out" "${sources[@]}"

count=$(grep -c '^msgid ' "$out")
echo "extract-messages: $((count - 1)) messages in $out"
