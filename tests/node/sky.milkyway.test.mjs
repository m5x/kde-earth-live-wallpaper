// SPDX-License-Identifier: MIT
// Checks of the shipped Milky Way map (package/contents/textures/milkyway.ktx and
// MILKY_WAY_SCALE in package/contents/data/sky-tables.mjs): the exact KTX 1.1 header of one
// BC1 4096x2048 image, a usable scale, and the orientation of the sky convention
// u = RA / 360°, v = 0.5 − Dec / 180° from BC1-decoded luminance (independent decoder in
// sky-files.mjs).
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

import { MILKY_WAY_SCALE } from "../../package/contents/data/sky-tables.mjs";
import { bc1Texel, readKtxHeader, separation } from "./sky-files.mjs";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const file = readFileSync(join(root, "package/contents/textures/milkyway.ktx"));
const W = 4096, H = 2048;

test("the map is one BC1 4096x2048 image in a KTX 1.1 file", () => {
    const h = readKtxHeader(file);
    assert.ok(h, "KTX 1.1 identifier");
    assert.deepEqual(h, {
        endianness: 0x04030201, glType: 0, glTypeSize: 1, glFormat: 0, glInternalFormat: 0x83f0,
        glBaseInternalFormat: 0x1907, pixelWidth: 4096, pixelHeight: 2048, pixelDepth: 0,
        numberOfArrayElements: 0, numberOfFaces: 1, numberOfMipmapLevels: 1, bytesOfKeyValueData: 0,
        imageSize: 4194304, dataOffset: 68,
    });
    assert.equal(file.length, 4194372);
});

test("the scale is finite and in (0, 1)", () => {
    assert.ok(Number.isFinite(MILKY_WAY_SCALE) && MILKY_WAY_SCALE > 0 && MILKY_WAY_SCALE < 1, String(MILKY_WAY_SCALE));
});

const data = file.subarray(68);
const linear = (c) => {
    const x = c / 255;
    return x <= 0.04045 ? x / 12.92 : Math.pow((x + 0.055) / 1.055, 2.4);
};

/** Mean linear luminance (solid-angle weighted) of the texels within r degrees of RA, Dec. */
function cap(ra0, dec0, r = 2) {
    let sum = 0, weights = 0;
    const y0 = Math.floor((90 - dec0 - r) / 180 * H), y1 = Math.ceil((90 - dec0 + r) / 180 * H);
    for (let y = y0; y <= y1; y++) {
        const dec = 90 - (y + 0.5) / H * 180, span = r / Math.cos(dec * Math.PI / 180) + 0.1;
        const x0 = Math.floor((ra0 - span) / 360 * W), x1 = Math.ceil((ra0 + span) / 360 * W);
        for (let i = x0; i <= x1; i++) {
            const x = ((i % W) + W) % W, ra = (x + 0.5) / W * 360;
            if (separation(ra, dec, ra0, dec0) > r)
                continue;
            const c = bc1Texel(data, W, x, y), w = Math.cos(dec * Math.PI / 180);
            sum += w * (0.2126 * linear(c[0]) + 0.7152 * linear(c[1]) + 0.0722 * linear(c[2]));
            weights += w;
        }
    }
    return sum / weights;
}

test("the galactic centre is bright where the sky convention puts it", () => {
    // Measured on the shipped map: the galactic-centre cap 0.421 (linear luminance of the
    // normalised map); the two galactic-pole caps and the RA- and Dec-mirrored caps 0 (below
    // upstream's noise floor), so every ratio is unbounded. The thresholds are the stated
    // minimums: a mirrored or shifted map puts a dark cap at the centre and fails them.
    const centre = cap(266.405, -28.936);
    const northPole = cap(192.859, 27.128), southPole = cap(12.859, -27.128);
    const raMirror = cap(93.595, -28.936), decMirror = cap(266.405, 28.936);
    assert.ok(centre > 0, `galactic centre ${centre}`);
    assert.ok(centre >= 10 * northPole, `centre ${centre}, north galactic pole ${northPole}`);
    assert.ok(centre >= 10 * southPole, `centre ${centre}, south galactic pole ${southPole}`);
    assert.ok(centre > 2 * raMirror, `centre ${centre}, RA-mirrored ${raMirror}`);
    assert.ok(centre > 2 * decMirror, `centre ${centre}, Dec-mirrored ${decMirror}`);
});
