// SPDX-License-Identifier: MIT
// Writes the stand-ins for the live cloud server's maps that tests/clouds/server.mjs serves:
//
//   map1.jpg, map2.jpg   two maps in the server's form, 1024 × 512 (tests/node/cloud-map-fixtures.mjs), which
//                        package/contents/ui/cloudpack.mjs packs into 1024 × 144 texels
//   whole.jpg            a complete progressive map of 2048 × 1024 texels, which cannot be packed. Decoded it takes more
//                        than Qt Quick's 2 MiB cache of unreferenced pictures, so a released one is gone
//   large.jpg            a complete progressive map of 8192 × 4096 texels, which cannot be packed
//   truncated.jpg        the first two thirds of map2.jpg
//   garbage.jpg          not a JPEG
//
// Usage: node tests/clouds/cloud-fixtures.mjs <directory>
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { blocks, FORMS, greyMap, jpeg, waves } from "../node/cloud-map-fixtures.mjs";

const dir = process.argv[2];
if (!dir) {
    console.error("usage: node tests/clouds/cloud-fixtures.mjs <directory>");
    process.exit(2);
}
fs.mkdirSync(dir, { recursive: true });
const map1 = jpeg(greyMap(waves, 1024), 1024, 512, FORMS.colour), map2 = jpeg(greyMap(blocks, 1024), 1024, 512, FORMS.colour);
const files = {
    "map1.jpg": map1,
    "map2.jpg": map2,
    "whole.jpg": execFileSync("magick", ["-", "-resize", "2048x1024!", "-interlace", "JPEG", "-quality", "60", "jpg:-"],
        { input: map1, maxBuffer: 1 << 28 }),
    "large.jpg": execFileSync("magick", ["-size", "8192x4096", "gradient:white-black", "-type", "Grayscale", "-interlace", "JPEG",
        "-quality", "60", "jpg:-"], { maxBuffer: 1 << 28 }),
    "truncated.jpg": map2.subarray(0, Math.floor(map2.length * 2 / 3)),
    "garbage.jpg": "not a JPEG image. ".repeat(64)
};
for (const [name, bytes] of Object.entries(files))
    fs.writeFileSync(path.join(dir, name), bytes);
