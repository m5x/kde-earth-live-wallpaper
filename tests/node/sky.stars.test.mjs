// SPDX-License-Identifier: MIT
// Checks of the shipped star table (package/contents/textures/star-table.png and the layout in
// package/contents/data/sky-tables.mjs) against Earth Now's stars.bin and the catalogue's
// proper motions (the pinned copies in tests/node/fixtures/sky-reference/, written by
// tools/sky-reference.sh): the file is an opaque 8-bit RGB PNG of the stated size, every
// record moved back from the shipped epoch to J2000.0 is upstream's star (position, magnitude,
// colour index), the order is by magnitude, the padding is zero and the proper motion was
// applied. The files are read with the independent readers in sky-files.mjs.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

import * as tables from "../../package/contents/data/sky-tables.mjs";
import { decOf, raOf, readPng, readStarsBin, separation, texel24, unpropagate } from "./sky-files.mjs";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const reference = (name) => readFileSync(join(root, "tests/node/fixtures/sky-reference", name));
const upstream = readStarsBin(reference("stars.bin"));
const motions = JSON.parse(reference("proper-motion.json").toString("utf8"));
const png = readPng(readFileSync(join(root, "package/contents/textures/star-table.png")));
const YEARS = tables.STAR_EPOCH - 2000;

function record(i) {
    const o = (Math.floor(i / tables.STAR_RECORDS_PER_ROW) * png.w + (i % tables.STAR_RECORDS_PER_ROW) * tables.STAR_TEXELS_PER_RECORD) * 3;
    return {
        ra: raOf(texel24(png.px, o)),
        dec: decOf(texel24(png.px, o + 3)),
        mag: png.px[o + 6] / 25 - 2,
        bv: png.px[o + 7] / 100 - 0.5,
        zero: png.px[o + 8],
    };
}

test("the star table is an opaque 8-bit RGB PNG 4096 texels wide with 1365 records of 3 texels per row", () => {
    assert.equal(png.colourType, 2);
    assert.equal(png.bitDepth, 8);
    assert.equal(png.interlace, 0);
    assert.deepEqual(png.chunks, ["IHDR", "IDAT", "IEND"]);
    assert.equal(tables.DATA_TABLE_WIDTH, 4096);
    assert.equal(tables.STAR_RECORDS_PER_ROW, 1365);
    assert.equal(tables.STAR_TEXELS_PER_RECORD, 3);
    assert.equal(png.w, tables.DATA_TABLE_WIDTH);
    assert.equal(png.h, Math.ceil(tables.STAR_COUNT / tables.STAR_RECORDS_PER_ROW));
});

test("the table holds upstream's stars at epoch J2030.0 in the J2000.0 equinox", () => {
    assert.equal(tables.STAR_COUNT, upstream.length);
    assert.equal(tables.STAR_COUNT, motions.length);
    assert.equal(tables.STAR_EPOCH, 2030);
    assert.equal(tables.STAR_EQUINOX, 2000);
});

test("every record moved back to J2000.0 is upstream's star: position, magnitude and B-V", () => {
    for (let i = 0; i < tables.STAR_COUNT; i++) {
        const r = record(i), u = upstream[i], [hr, pmRA, pmDE] = motions[i];
        const back = unpropagate(r.ra, r.dec, pmRA, pmDE, YEARS);
        const position = separation(back.ra, back.dec, u.ra, u.dec);
        const mag = Math.abs(r.mag - u.mag);
        const bv = Math.abs(r.bv - Math.min(2.05, Math.max(-0.5, u.bv)));
        assert.ok(position <= 1e-4, `record ${i} (HR ${hr}): ${position}° from upstream`);
        assert.ok(mag <= 0.02 + 1e-6, `record ${i} (HR ${hr}): magnitude ${r.mag} vs ${u.mag}`);
        assert.ok(bv <= 0.005 + 1e-6, `record ${i} (HR ${hr}): B-V ${r.bv} vs ${u.bv}`);
        assert.equal(r.zero, 0, `record ${i}: third byte of texel 2`);
    }
});

test("magnitudes do not decrease in table order", () => {
    for (let i = 1; i < tables.STAR_COUNT; i++)
        assert.ok(record(i).mag >= record(i - 1).mag, `record ${i}`);
});

test("the padding of every row and every texel after the last record is zero", () => {
    const perRow = tables.STAR_RECORDS_PER_ROW;
    for (let y = 0; y < png.h; y++)
        for (let o = (y * png.w + perRow * 3) * 3; o < (y + 1) * png.w * 3; o++)
            assert.equal(png.px[o], 0, `byte ${o} of row ${y}'s padding`);
    const start = (Math.floor(tables.STAR_COUNT / perRow) * png.w + (tables.STAR_COUNT % perRow) * 3) * 3;
    assert.ok(start < png.px.length, "the last row has padding");
    for (let o = start; o < png.px.length; o++)
        assert.equal(png.px[o], 0, `byte ${o}`);
});

test("proper motion was applied: HR 4550 stands 30 years of its motion from its J2000.0 place", () => {
    const i = motions.findIndex(([hr]) => hr === 4550);
    assert.ok(i >= 0);
    const [, pmRA, pmDE] = motions[i];
    const r = record(i), u = upstream[i];
    const movedArcsec = separation(r.ra, r.dec, u.ra, u.dec) * 3600;
    const expected = YEARS * Math.hypot(pmRA, pmDE) / 1000;
    assert.ok(Math.abs(movedArcsec - expected) <= 1, `moved ${movedArcsec}", expected ${expected}"`);
    // HR 4550 is the catalogue's fastest star.
    assert.ok(motions.every(([, a, d]) => Math.hypot(a, d) <= Math.hypot(pmRA, pmDE)));
});
