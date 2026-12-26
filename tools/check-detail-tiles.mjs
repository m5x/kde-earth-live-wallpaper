// SPDX-License-Identifier: MIT
// Checks a folder of detail tiles against what the renderer reads: exactly the files that
// package/contents/ui/detail.mjs names, each a KTX 1.1 file of one square picture with one level, of the given
// side and in the map's format: BC1 by day, BC3 with the water in alpha by night.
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
/** The bytes of the header's field glInternalFormat, and the KTX internal formats by name. */
const FORMAT_AT = 28;
const FORMATS = {
    0x8c4c: "sRGB BC1",   // GL_COMPRESSED_SRGB_S3TC_DXT1_EXT
    0x83f0: "BC1",        // GL_COMPRESSED_RGB_S3TC_DXT1_EXT
    0x83f3: "BC3",        // GL_COMPRESSED_RGBA_S3TC_DXT5_EXT
};
const MAPS = {
    day: { side: Number(daySide), format: 0x8c4c, base: 0x1907, blockBytes: 8, holds: "" },
    night: { side: Number(nightSide), format: 0x83f3, base: 0x1908, blockBytes: 16, holds: " with the water in alpha" },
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
    const { side, format, base, blockBytes, holds } = MAPS[name.split("-")[0]];
    const blocks = side * side / 16 * blockBytes, file = readFileSync(join(dir, name));
    if (file.length < DATA || !file.subarray(0, IDENTIFIER.length).equals(IDENTIFIER)) {
        failures.push(`${name} is no KTX 1.1 file`);
        continue;
    }
    // The format first: another one has other sizes too.
    const got = file.readUInt32LE(FORMAT_AT);
    if (got !== format) {
        failures.push(`${name} is ${FORMATS[got] ?? `in the format 0x${got.toString(16)}`}, expected ${FORMATS[format]}${holds}`);
        continue;
    }
    if (file.length !== DATA + blocks) {
        failures.push(`${name} has ${file.length} bytes, expected ${DATA + blocks}`);
        continue;
    }
    const expected = {
        endianness: 0x04030201, glType: 0, glTypeSize: 1, glFormat: 0, glInternalFormat: format, glBaseInternalFormat: base,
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
