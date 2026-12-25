// SPDX-License-Identifier: MIT
// Writes the cloud maps of tests/render/tst_clouds.qml into the render fixture directory, all in the live
// server's form (tests/node/cloud-map-fixtures.mjs), 1024 × 512 unless stated, JPEG quality 100:
//
//   clouds-waves.jpg, clouds-blocks.jpg, clouds-black.jpg   the whole maps: waves, hard-edged squares, and no
//                                                           cloud at all within 67.5°
//   …-packed.jpg                                            the same maps packed by the assembled cloudpack.mjs
//   clouds-waves-double.jpg, clouds-blocks-double.jpg       the same waves and squares in maps of 2048 × 1024, which
//                                                           decoded at half their size have 1024 × 512 texels
//   clouds-….grey                                           the texels of the whole map, one byte each, row by row
//   clouds-uniform-small.png, clouds-uniform-large.png      one grey, 64 × 32 and 4096 × 2048
//
// Quality 100, because coarser quantisation breaks the mirror image where the fade begins within a block.
//
// Usage: node tests/render/clouds-fixtures.mjs <fixture directory> (after tools/build.sh)
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { packCloudMap } from "../../build/package/contents/ui/cloudpack.mjs";
import { blocks, decoded, FORMS, greyMap, jpeg, waves } from "../node/cloud-map-fixtures.mjs";

const fixtureDir = process.argv[2];
if (!fixtureDir) {
    console.error("usage: node tests/render/clouds-fixtures.mjs <fixture directory>");
    process.exit(2);
}
fs.mkdirSync(fixtureDir, { recursive: true });

const WIDTH = 1024;

// Writes the map of the given width whole and packed; returns the whole file and the path without its suffix.
function writeMap(name, value, width) {
    const whole = jpeg(greyMap(value, width), width, width / 2, FORMS.colour), packed = packCloudMap(whole);
    if (packed.reason)
        throw new Error("the map " + name + " cannot be packed: " + packed.reason);
    const file = path.join(fixtureDir, "clouds-" + name);
    fs.writeFileSync(file + ".jpg", whole);
    fs.writeFileSync(file + "-packed.jpg", packed.bytes);
    return { whole, file };
}

for (const [name, value] of Object.entries({ waves, blocks, black: () => 0 })) {
    const { whole, file } = writeMap(name, value, WIDTH);
    fs.writeFileSync(file + ".grey", decoded(whole).filter((v, i) => i % 3 === 0));
}
writeMap("waves-double", waves, 2 * WIDTH);
writeMap("blocks-double", blocks, 2 * WIDTH);
for (const [name, size] of [["small", "64x32"], ["large", "4096x2048"]])
    execFileSync("magick", ["-size", size, "xc:#9A9A9A", "-strip", "-define", "png:exclude-chunks=date,time",
        "PNG24:" + path.join(fixtureDir, "clouds-uniform-" + name + ".png")]);
