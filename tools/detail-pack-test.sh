#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# The install check of the detail pack without NASA's files: a small pack of generated tiles (264×264 texels,
# one colour a tile, tests/render/detail-fixtures.mjs) is assembled by tools/detail-pack.sh as the real one is
# and checked by tools/check-detail-pack.sh. Needs build/package (tools/build.sh) and the dev shell; no
# network. Writes only build/detail-pack/ and the check's scratch directory below build/scratch/.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

out=build/detail-pack
rm -rf "$out"
node tests/render/detail-fixtures.mjs "$out/fixtures"
tools/detail-pack.sh "$out/fixtures/colours" "$out"
id=$(node -p 'JSON.parse(fs.readFileSync("tools/detail-pack/metadata.json", "utf8")).KPlugin.Id')
tools/check-detail-pack.sh "$out/$id"-*.tar.xz 264 264
