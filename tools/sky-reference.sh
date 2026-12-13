#!/usr/bin/env bash
# Write the pinned reference values the night-sky data tests compare the shipped files with,
# into tests/node/fixtures/sky-reference/. Run it in the dev shell (Node) with network access;
# git and curl come from the host:
#
#     nix develop --command tools/sky-reference.sh
#
# The files, committed so that the gate needs no network:
#   stars.bin           Earth Now's web/data/stars.bin, verbatim: float32 RA, Dec (J2000.0),
#                       V, B−V per star, sorted by magnitude (stable, catalogue order)
#   sky.json            Earth Now's web/data/sky.json, verbatim: figure lines, constellation
#                       names, deep-sky objects
#   proper-motion.json  [HR, pmRA, pmDE] per star of the Yale Bright Star Catalogue with a
#                       position, in the order of stars.bin, in integer milliarcseconds per year
#                       (pmRA is the projected cos(Dec)·dRA/dt), exact from the catalogue
# Sources are fetched into .scratch/sky/ and verified by SHA-256 (tools/sky-sources.sh). The
# output is byte-identical on every run. See docs/development.md "Night-sky data".
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

sky_tool=sky-reference
# shellcheck source=tools/sky-sources.sh
. tools/sky-sources.sh

command -v node >/dev/null || fail "node not found; run in the dev shell"
command -v git >/dev/null || fail "git not found"
command -v curl >/dev/null || fail "curl not found"

out=tests/node/fixtures/sky-reference

fetch_bsc5
fetch_earthnow web/data/stars.bin web/data/sky.json

tmp="$sky_cache/reference"
rm -rf "$tmp"
mkdir -p "$tmp" "$out"
cp "$sky_cache/earth-now/stars.bin" "$sky_cache/earth-now/sky.json" "$tmp/"

# The proper motions in the order of stars.bin: every catalogue record with a position and a
# V magnitude (the records build.py keeps), sorted by V, then HR.
node --input-type=module - "$sky_cache/bsc5.dat.gz" "$tmp/proper-motion.json" <<'EOF'
import { readFileSync, writeFileSync } from "node:fs";
import zlib from "node:zlib";

const [catalogue, target] = process.argv.slice(2);
const text = zlib.gunzipSync(readFileSync(catalogue)).toString("latin1");
const integer = /^\s*[+-]?\d+\s*$/, decimal = /^\s*[+-]?(\d+\.?\d*|\.\d+)\s*$/;
const mas = (field) => {
    if (!decimal.test(field))
        throw new Error(`proper motion ${JSON.stringify(field)} is not a number`);
    return Math.round(Number(field) * 1000);
};
const rows = [];
for (const line of text.split("\n")) {
    const position = [line.slice(75, 77), line.slice(77, 79), line.slice(84, 86), line.slice(86, 88), line.slice(88, 90)];
    if (!position.every((f) => integer.test(f)) || !decimal.test(line.slice(79, 83)) || !decimal.test(line.slice(102, 107)))
        continue;
    rows.push({ hr: Number(line.slice(0, 4)), mag: Number(line.slice(102, 107)), pmRA: mas(line.slice(148, 154)), pmDE: mas(line.slice(154, 160)) });
}
rows.sort((a, b) => a.mag - b.mag || a.hr - b.hr);
writeFileSync(target, "[\n" + rows.map((r) => JSON.stringify([r.hr, r.pmRA, r.pmDE])).join(",\n") + "\n]\n");
EOF

for file in stars.bin sky.json proper-motion.json; do
    cp "$tmp/$file" "$out/$file"
    printf 'sky-reference: %-50s %8s bytes\n' "$out/$file" "$(stat -c %s "$out/$file")"
done
(cd "$out" && sha256sum stars.bin sky.json proper-motion.json)
echo "sky-reference: done"
