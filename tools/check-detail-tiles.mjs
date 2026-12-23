// SPDX-License-Identifier: MIT
// Checks a folder of detail tiles against what the renderer reads: exactly the files that
// package/contents/ui/detail.mjs names, each a KTX 1.1 file of one square BC1 picture with one level, in the
// map's format and of the given side.
//
// Usage: node tools/check-detail-tiles.mjs <tiles-dir> <day side> <night side>
import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { folderFiles } from "../package/contents/ui/detail.mjs";

const [dir, daySide, nightSide] = process.argv.slice(2);
if (!(Number(daySide) > 0 && Number(nightSide) > 0)) {
    console.error("usage: node tools/check-detail-tiles.mjs <tiles-dir> <day side> <night side>");
    process.exit(2);
}

const IDENTIFIER = Buffer.from([0xab, 0x4b, 0x54, 0x58, 0x20, 0x31, 0x31, 0xbb, 0x0d, 0x0a, 0x1a, 0x0a]);
/** Bytes before the blocks: the header without key/value data, and the size of the image. */
const DATA = 68;
const MAPS = {
    day: { side: Number(daySide), format: 0x8c4c },       // GL_COMPRESSED_SRGB_S3TC_DXT1_EXT
    night: { side: Number(nightSide), format: 0x83f0 },   // GL_COMPRESSED_RGB_S3TC_DXT1_EXT
};
const failures = [];

const names = folderFiles(), found = readdirSync(dir);
for (const name of found.filter((name) => !names.includes(name)))
    failures.push(`${name} is not a tile`);

for (const name of names) {
    if (!found.includes(name)) {
        failures.push(`${name} is missing`);
        continue;
    }
    const { side, format } = MAPS[name.split("-")[0]], blocks = side * side / 2, file = readFileSync(join(dir, name));
    if (file.length !== DATA + blocks || !file.subarray(0, IDENTIFIER.length).equals(IDENTIFIER)) {
        failures.push(`${name} has ${file.length} bytes or is no KTX 1.1 file; expected ${DATA + blocks} bytes`);
        continue;
    }
    const expected = {
        endianness: 0x04030201, glType: 0, glTypeSize: 1, glFormat: 0, glInternalFormat: format, glBaseInternalFormat: 0x1907,
        pixelWidth: side, pixelHeight: side, pixelDepth: 0, numberOfArrayElements: 0, numberOfFaces: 1,
        numberOfMipmapLevels: 1, bytesOfKeyValueData: 0, imageSize: blocks,
    };
    Object.entries(expected).forEach(([field, value], i) => {
        const got = file.readUInt32LE(IDENTIFIER.length + 4 * i);
        if (got !== value)
            failures.push(`${name}: ${field} is ${got}, expected ${value}`);
    });
}

if (failures.length > 0) {
    for (const failure of failures)
        console.error(`check-detail-tiles: ${failure}`);
    process.exit(1);
}
console.log(`check-detail-tiles: ${names.length} tiles, ${daySide} texels a side by day and ${nightSide} by night`);
