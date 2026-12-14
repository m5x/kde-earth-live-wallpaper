// SPDX-License-Identifier: MIT
// Writes the Milky Way fixture maps of the render tests (tests/render/tst_*.qml) as BC1
// KTX 1.1 files in the shipped map's form, encoded with the derivation's own BC1 encoder and KTX
// writer (tools/sky/milkyway.mjs), in the map convention u = RA / 360°, v = 0.5 − Dec / 180°:
// - milkyway-black.ktx: 64×32, every texel black, so the Milky Way adds exactly nothing;
// - milkyway-white.ktx: 64×32, every texel white, so the Milky Way lights the whole sky
//   (tests/render/tst_earthmoon.qml: no sky light shows through the Moon);
// - milkyway-spot.ktx: 1024×512, black with one white disc of SPOT_RADIUS around the J2000.0
//   position (SPOT_RA, SPOT_DEC); a texel is white when its centre lies within SPOT_RADIUS of
//   the position on the sphere.
// Deterministic: every run writes the same bytes.
//
// Usage: node tests/render/milkyway-fixtures.mjs <out-dir>
import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { GL_COMPRESSED_RGB_S3TC_DXT1_EXT, GL_RGB, encodeBc1, ktx1 } from "../../tools/sky/milkyway.mjs";

// The spot, degrees. tests/render/tst_milkyway.qml holds the same values: its cases' places and
// instants were chosen so that the spot stands in the sky of their frames.
const SPOT_RA = 280;
const SPOT_DEC = 30;
const SPOT_RADIUS = 3;

const outDir = process.argv[2];
if (!outDir) {
    console.error("usage: node tests/render/milkyway-fixtures.mjs <out-dir>");
    process.exit(2);
}

const DEG = Math.PI / 180;

function unit(ra, dec) {
    return [Math.cos(dec * DEG) * Math.cos(ra * DEG), Math.sin(dec * DEG), -Math.cos(dec * DEG) * Math.sin(ra * DEG)];
}

function write(name, width, height, white) {
    const px = Buffer.alloc(width * height * 3);
    for (let y = 0; y < height; y++)
        for (let x = 0; x < width; x++)
            if (white((x + 0.5) / width * 360, 90 - (y + 0.5) / height * 180))
                px.fill(255, (y * width + x) * 3, (y * width + x) * 3 + 3);
    writeFileSync(join(outDir, name), ktx1(width, height, GL_COMPRESSED_RGB_S3TC_DXT1_EXT, GL_RGB, encodeBc1(px, width, height)));
}

write("milkyway-black.ktx", 64, 32, () => false);
write("milkyway-white.ktx", 64, 32, () => true);

const spot = unit(SPOT_RA, SPOT_DEC);
const cosRadius = Math.cos(SPOT_RADIUS * DEG);
write("milkyway-spot.ktx", 1024, 512, (ra, dec) => {
    const p = unit(ra, dec);
    return p[0] * spot[0] + p[1] * spot[1] + p[2] * spot[2] >= cosRadius;
});
