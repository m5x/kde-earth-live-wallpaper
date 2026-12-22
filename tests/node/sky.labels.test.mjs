// SPDX-License-Identifier: MIT
// Checks of the shipped figure lines, names and deep-sky objects (sky-lines.png,
// sky-labels.mjs, SkyNames.qml) against Earth Now's sky.json (the pinned copy in
// tests/node/fixtures/sky-reference/): the line table is an opaque 8-bit RGB PNG whose segments
// are upstream's, the names and objects equal upstream's, every name is a literal message in
// SkyNames.qml, and the message extraction finds them.
import { test } from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdirSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

import * as tables from "../../package/contents/data/sky-tables.mjs";
import { DSO, NAMES } from "../../package/contents/data/sky-labels.mjs";
import { decOf, raOf, readPng, texel24 } from "./sky-files.mjs";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const sky = JSON.parse(readFileSync(join(root, "tests/node/fixtures/sky-reference/sky.json"), "utf8"));
const png = readPng(readFileSync(join(root, "package/contents/textures/sky-lines.png")));
const qml = readFileSync(join(root, "package/contents/ui/SkyNames.qml"), "utf8");
const CONSTELLATION = "@label:sky constellation name (Latin)";
const OBJECT = "@label:sky common name of a deep-sky object";

// Upstream's segments: each polyline [rank, [ra0, dec0, ra1, dec1, ...]] of n points gives n − 1.
const upstreamSegments = [];
for (const [, c] of sky.lines)
    for (let i = 0; i + 3 < c.length; i += 2)
        upstreamSegments.push([c[i], c[i + 1], c[i + 2], c[i + 3]]);

const perRow = tables.LINE_SEGMENTS_PER_ROW;

test("the line table is an opaque 8-bit RGB PNG 4096 texels wide with 1024 segments of 4 texels per row", () => {
    assert.equal(png.colourType, 2);
    assert.equal(png.bitDepth, 8);
    assert.equal(png.interlace, 0);
    assert.deepEqual(png.chunks, ["IHDR", "IDAT", "IEND"]);
    assert.equal(tables.LINE_SEGMENTS_PER_ROW, 1024);
    assert.equal(tables.LINE_TEXELS_PER_SEGMENT, 4);
    assert.equal(png.w, tables.DATA_TABLE_WIDTH);
    assert.equal(png.h, Math.ceil(tables.LINE_SEGMENT_COUNT / perRow));
});

test("every segment is upstream's within half a quantisation step", () => {
    assert.equal(tables.LINE_SEGMENT_COUNT, upstreamSegments.length);
    const raTolerance = 360 / 2 ** 25 + 1e-9, decTolerance = 180 / (2 * (2 ** 24 - 1)) + 1e-9;
    const raDiff = (a, b) => Math.abs(((a - b + 540) % 360) - 180);
    upstreamSegments.forEach((u, i) => {
        const o = (Math.floor(i / perRow) * png.w + (i % perRow) * 4) * 3;
        const s = [raOf(texel24(png.px, o)), decOf(texel24(png.px, o + 3)), raOf(texel24(png.px, o + 6)), decOf(texel24(png.px, o + 9))];
        assert.ok(raDiff(s[0], u[0]) <= raTolerance && raDiff(s[2], u[2]) <= raTolerance, `segment ${i} RA: ${s} vs ${u}`);
        assert.ok(Math.abs(s[1] - u[1]) <= decTolerance && Math.abs(s[3] - u[3]) <= decTolerance, `segment ${i} Dec: ${s} vs ${u}`);
    });
    const end = (Math.floor(upstreamSegments.length / perRow) * png.w + (upstreamSegments.length % perRow) * 4) * 3;
    assert.ok(png.px.subarray(end).every((b) => b === 0), "padding after the last segment is zero");
});

test("the constellation names equal upstream's", () => {
    assert.equal(NAMES.length, sky.names.length);
    NAMES.forEach((n, i) => {
        const [ra, dec, rank, text] = sky.names[i];
        assert.equal(n.type, "name");
        assert.ok(Math.abs(n.ra - ra) <= 1e-9 && Math.abs(n.dec - dec) <= 1e-9, `${n.key} position`);
        assert.equal(n.rank, rank, n.key);
        assert.equal(n.text, text, n.key);
    });
    assert.equal(new Set(NAMES.map((n) => n.key)).size, NAMES.length, "name keys are unique");
});

test("the deep-sky objects equal upstream's", () => {
    assert.equal(DSO.length, sky.dso.length);
    DSO.forEach((d, i) => {
        const [ra, dec, kind, mag, desig, name] = sky.dso[i];
        const label = `object ${i} ${desig || name}`;
        assert.equal(d.type, "dso");
        assert.ok(Math.abs(d.ra - ra) <= 1e-9 && Math.abs(d.dec - dec) <= 1e-9, `${label} position`);
        assert.equal(d.kind, kind, label);
        assert.equal(d.mag, mag, label);
        assert.equal(d.desig, desig, label);
        assert.equal(d.name, name, label);
    });
});

/** The [key, context, text] of every message entry in SkyNames.qml's two maps. */
function qmlEntries() {
    const pattern = /^ {8}("(?:[^"\\]|\\.)*"): tr\.i18nc\(("(?:[^"\\]|\\.)*"), ("(?:[^"\\]|\\.)*")\),$/gm;
    return [...qml.matchAll(pattern)].map((m) => [JSON.parse(m[1]), JSON.parse(m[2]), JSON.parse(m[3])]);
}

test("SkyNames.qml holds every name as a literal message keyed as sky-labels.mjs", () => {
    const entries = qmlEntries();
    for (const n of NAMES)
        assert.ok(qml.includes(`        ${JSON.stringify(n.key)}: tr.i18nc(${JSON.stringify(CONSTELLATION)}, ${JSON.stringify(n.text)}),`), n.key);
    const named = DSO.filter((d) => d.name);
    for (const d of named)
        assert.ok(qml.includes(`        ${JSON.stringify(d.desig || d.src)}: tr.i18nc(${JSON.stringify(OBJECT)}, ${JSON.stringify(d.name)}),`), d.name);
    assert.equal(entries.length, NAMES.length + named.length, "no other messages");
    const designations = new Set(DSO.map((d) => d.desig).filter((x) => x));
    for (const [key, , text] of entries)
        assert.ok(!designations.has(text), `${key}: a designation is a message`);
});

test("the message extraction finds every constellation name and common name", () => {
    const dir = join(root, "build/scratch/node-sky");
    mkdirSync(dir, { recursive: true });
    const pot = join(dir, "sky.pot");
    execFileSync("bash", [join(root, "tools/extract-messages.sh"), pot], { cwd: root, stdio: "pipe" });
    const text = readFileSync(pot, "utf8");
    const pairs = new Set([...text.matchAll(/^msgctxt (".*")\nmsgid (".*")$/gm)]
        .map((m) => `${JSON.parse(m[1])}\u0000${JSON.parse(m[2])}`));
    for (const n of NAMES)
        assert.ok(pairs.has(`${CONSTELLATION}\u0000${n.text}`), n.text);
    for (const d of DSO.filter((x) => x.name))
        assert.ok(pairs.has(`${OBJECT}\u0000${d.name}`), d.name);
});
