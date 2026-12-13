// SPDX-License-Identifier: MIT
// Checks of the night-sky derivation in tools/sky/ on synthetic input built here: the BSC5
// parser on fixed-width lines, the proper-motion propagation, the PNG writer, Python-style
// rounding, the generated SkyNames.qml, and the BC1 encoder and KTX 1.1 writer.
import { test } from "node:test";
import assert from "node:assert/strict";

import { DEFAULT_BV, parseBsc5, propagate } from "../../tools/sky/stars.mjs";
import { encodePng } from "../../tools/sky/png.mjs";
import { r3, round3, skyNamesQml } from "../../tools/sky/labels.mjs";
import { encodeBc1, ktx1 } from "../../tools/sky/milkyway.mjs";
import { decodeBc1, readPng } from "./sky-files.mjs";

/** A bsc5.dat line with the given fields at their catalogue columns (0-based slices). */
function bscLine(f) {
    const line = Array(197).fill(" ");
    const put = (start, end, value) => {
        if (value === undefined)
            return;
        const text = String(value).padStart(end - start, " ");
        assert.equal(text.length, end - start, `field ${start}..${end}`);
        line.splice(start, end - start, ...text);
    };
    put(0, 4, f.hr);
    put(75, 77, f.rah);
    put(77, 79, f.ram);
    put(79, 83, f.ras);
    put(83, 84, f.sign);
    put(84, 86, f.decd);
    put(86, 88, f.decm);
    put(88, 90, f.decs);
    put(102, 107, f.mag);
    put(109, 114, f.bv);
    put(148, 154, f.pmRA);
    put(154, 160, f.pmDE);
    return line.join("");
}

const SIRIUS = { hr: 2491, rah: "06", ram: "45", ras: "08.9", sign: "-", decd: "16", decm: "42", decs: "58",
    mag: "-1.46", bv: " 0.00", pmRA: "-0.553", pmDE: "-1.205" };

test("a well-formed catalogue line gives RA, Dec, V, B-V and the proper motion", () => {
    const [s] = parseBsc5(bscLine(SIRIUS));
    assert.equal(s.hr, 2491);
    assert.ok(Math.abs(s.ra - (6 + 45 / 60 + 8.9 / 3600) * 15) < 1e-12);
    assert.ok(Math.abs(s.dec - -(16 + 42 / 60 + 58 / 3600)) < 1e-12);
    assert.equal(s.mag, -1.46);
    assert.equal(s.bv, 0);
    assert.equal(s.pmRA, -0.553);
    assert.equal(s.pmDE, -1.205);
});

test("a line without a position is skipped, a missing B-V becomes 0.6", () => {
    const noPosition = bscLine({ hr: 92, mag: " 5.00", bv: " 0.10" });
    const noBv = bscLine(Object.assign({}, SIRIUS, { hr: 7, bv: undefined, mag: " 4.00" }));
    const stars = parseBsc5([noPosition, noBv].join("\n"));
    assert.equal(stars.length, 1);
    assert.equal(stars[0].hr, 7);
    assert.equal(DEFAULT_BV, 0.6);
    assert.equal(stars[0].bv, 0.6);
});

test("stars are sorted by magnitude, then HR", () => {
    const lines = [[30, " 3.00"], [10, " 3.00"], [20, " 1.00"], [5, " 4.50"]]
        .map(([hr, mag]) => bscLine(Object.assign({}, SIRIUS, { hr, mag })));
    assert.deepEqual(parseBsc5(lines.join("\n")).map((s) => s.hr), [20, 10, 30, 5]);
});

const ARCSEC_DEG = 1 / 3600;
const star = (ra, dec, pmRA, pmDE) => ({ hr: 1, ra, dec, mag: 1, bv: 0, pmRA, pmDE });

test("propagation without proper motion leaves the position unchanged", () => {
    for (const [ra, dec] of [[0, 0], [123.456, -45.6], [359.9, 89.5], [10, -89.9]]) {
        const p = propagate(star(ra, dec, 0, 0), 30);
        assert.ok(Math.abs(p.ra - ra) < 1e-9 && Math.abs(p.dec - dec) < 1e-9, `${ra} ${dec}`);
    }
});

test("propagation divides the projected RA motion by cos Dec and moves Dec by pmDE", () => {
    let p = propagate(star(100, 0, 1, 0), 30);
    assert.ok(Math.abs(p.ra - (100 + 30 * ARCSEC_DEG)) < 1e-9, `RA ${p.ra}`);
    assert.ok(Math.abs(p.dec) < 1e-9, `Dec ${p.dec}`);
    p = propagate(star(100, 60, 1, 0), 30);
    assert.ok(Math.abs(p.ra - (100 + 60 * ARCSEC_DEG)) < 1e-9, `RA ${p.ra}`);
    p = propagate(star(200, 20, 0, -1), 30);
    assert.ok(Math.abs(p.dec - (20 - 30 * ARCSEC_DEG)) < 1e-9, `Dec ${p.dec}`);
    assert.ok(Math.abs(p.ra - 200) < 1e-9, `RA ${p.ra}`);
});

test("a star crossing the north pole keeps a valid direction and an RA in [0, 360)", () => {
    // 0.001° from the pole, moving north by 0.0025° (pmDE 0.3"/yr for 30 years).
    const p = propagate(star(45, 89.999, 0, 0.3), 30);
    assert.ok(Number.isFinite(p.ra) && p.ra >= 0 && p.ra < 360, `RA ${p.ra}`);
    assert.ok(Number.isFinite(p.dec) && p.dec <= 90, `Dec ${p.dec}`);
    // It passed the pole: now 0.0015° from it on the opposite meridian.
    assert.ok(Math.abs(p.dec - (90 - 0.0015)) < 1e-9, `Dec ${p.dec}`);
    assert.ok(Math.abs(p.ra - 225) < 1e-6, `RA ${p.ra}`);
    const q = propagate(star(359.99999, 0, -1, 0), 30);
    assert.ok(q.ra >= 0 && q.ra < 360 && Math.abs(q.ra - (359.99999 - 30 * ARCSEC_DEG)) < 1e-9, `RA ${q.ra}`);
    const r = propagate(star(0.000001, 0, -1, 0), 30);
    assert.ok(r.ra >= 0 && r.ra < 360, `RA ${r.ra}`);
});

test("the PNG writer is deterministic and writes opaque 8-bit RGB", () => {
    const w = 5, h = 3, px = new Uint8Array(w * h * 3).map((_, i) => (i * 37) & 255);
    const a = encodePng(w, h, px), b = encodePng(w, h, px);
    assert.ok(a.equals(b));
    const png = readPng(a);
    assert.equal(png.colourType, 2);
    assert.equal(png.bitDepth, 8);
    assert.deepEqual(png.chunks, ["IHDR", "IDAT", "IEND"]);
    assert.equal(png.w, w);
    assert.equal(png.h, h);
    assert.deepEqual([...png.px], [...px]);
});

test("round3 is Python's round(x, 3): exact ties to even, other values to nearest", () => {
    assert.equal(round3(0.0625), 0.062);
    assert.equal(round3(0.1875), 0.188);
    assert.equal(round3(-0.0625), -0.062);
    assert.equal(round3(0.0005), 0.001);   // the double is above 0.0005: not a tie
    assert.equal(round3(12.3456), 12.346);
    assert.equal(r3(-0.5), 359.5);
    assert.equal(r3(360.25), 0.25);
});

test("SkyNames.qml holds every name as a literal message and no designation", () => {
    const names = [
        { type: "name", key: "Ori", ra: 83, dec: 1, rank: 1, text: "Orion" },
        { type: "name", key: "Ser2", ra: 275, dec: -5, rank: 3, text: "Serpens" },
    ];
    const dso = [
        { type: "dso", kind: "neb", ra: 283.4, dec: 33, mag: 8.8, desig: "M57", name: "Ring Nebula" },
        { type: "dso", kind: "gal", ra: 80, dec: -69, mag: 0.9, desig: "", name: "Large Magellanic Cloud", src: "LMC" },
        { type: "dso", kind: "oc", ra: 100, dec: 9.9, mag: 3.9, desig: "NGC 2244", name: "", src: "NGC 2244" },
    ];
    const qml = skyNamesQml(names, dso, { d3cCommit: "d3c", earthnowCommit: "en" });
    const body = qml.split("\n").filter((l) => !l.startsWith("//"));
    assert.deepEqual(body, [
        "import QtQuick",
        "import org.kde.ki18n",
        "",
        "QtObject {",
        "    property KI18nContext tr: KI18nContext { translationDomain: \"plasma_wallpaper_io.github.m5x.earthlive\" }",
        "    readonly property var constellations: ({",
        "        \"Ori\": tr.i18nc(\"@label:sky constellation name (Latin)\", \"Orion\"),",
        "        \"Ser2\": tr.i18nc(\"@label:sky constellation name (Latin)\", \"Serpens\"),",
        "    })",
        "    readonly property var objects: ({",
        "        \"M57\": tr.i18nc(\"@label:sky common name of a deep-sky object\", \"Ring Nebula\"),",
        "        \"LMC\": tr.i18nc(\"@label:sky common name of a deep-sky object\", \"Large Magellanic Cloud\"),",
        "    })",
        "}",
        "",
    ]);
    assert.ok(!qml.includes("NGC 2244"));
});

/** An 8-bit RGB image of w × h filled by colourAt(x, y). */
function image(w, h, colourAt) {
    const px = new Uint8Array(w * h * 3);
    for (let y = 0; y < h; y++)
        for (let x = 0; x < w; x++)
            px.set(colourAt(x, y), (y * w + x) * 3);
    return px;
}

test("BC1: a constant block has both endpoints at its 565 colour and index word 0", () => {
    const block = encodeBc1(image(4, 4, () => [200, 100, 40]), 4, 4);
    const c565 = (Math.round(200 * 31 / 255) << 11) | (Math.round(100 * 63 / 255) << 5) | Math.round(40 * 31 / 255);
    assert.equal(block.length, 8);
    assert.equal(block.readUInt16LE(0), c565);
    assert.equal(block.readUInt16LE(2), c565);
    assert.equal(block.readUInt32LE(4), 0);
});

test("BC1: a two-colour block decodes within one 565 step of every texel", () => {
    // The encoder takes the per-channel maximum and minimum as endpoints, so two colours whose
    // channels rise together (a bright and a dim tone, as in the Milky Way) are its endpoints.
    const a = [230, 170, 120], b = [40, 30, 20];
    const px = image(8, 4, (x, y) => ((x + y) % 3 === 0 ? a : b));
    const decoded = decodeBc1(encodeBc1(px, 8, 4), 8, 4);
    const step = [255 / 31, 255 / 63, 255 / 31];
    for (let i = 0; i < px.length; i++)
        assert.ok(Math.abs(decoded[i] - px[i]) <= step[i % 3], `texel byte ${i}: ${decoded[i]} vs ${px[i]}`);
});

test("KTX 1.1: the header of a BC1 image is written field by field", () => {
    const data = Buffer.alloc(16, 7);
    const file = ktx1(8, 4, 0x83f0, 0x1907, data);
    assert.equal(file.length, 68 + data.length);
    assert.deepEqual([...file.subarray(0, 12)], [0xab, 0x4b, 0x54, 0x58, 0x20, 0x31, 0x31, 0xbb, 0x0d, 0x0a, 0x1a, 0x0a]);
    const field = (i) => file.readUInt32LE(12 + 4 * i);
    assert.deepEqual([...Array(13).keys()].map(field), [0x04030201, 0, 1, 0, 0x83f0, 0x1907, 8, 4, 0, 0, 1, 1, 0]);
    assert.equal(file.readUInt32LE(64), 16);
    assert.ok(file.subarray(68).equals(data));
});
