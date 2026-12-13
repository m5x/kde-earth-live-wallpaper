// SPDX-License-Identifier: MIT
// Builds the shipped place data from a GeoNames cities dump (docs/place.md):
//
//     nix develop --command node tools/build-places.mjs            # write both data files
//     nix develop --command node tools/build-places.mjs --measure  # sizes per threshold
//
// Options: --dump <name> (default DUMP below), --threshold <n> (default THRESHOLD below).
// --measure prints the city count and the size of cities.mjs for each multiple of 1000 from
// the dump's smallest population up to the first threshold whose file fits MAX_BYTES.
// Downloads https://download.geonames.org/export/dump/<dump>.zip into the git-ignored
// .scratch/geonames/ (a file already there is reused, so the outputs can be rebuilt from the
// same bytes), prints its SHA-256, extracts <dump>.txt, and writes
// package/contents/data/cities.mjs and package/contents/data/default-places.mjs. The same dump
// bytes always give byte-identical outputs. Node built-ins only.
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { crc32, inflateRawSync } from "node:zlib";

import { deriveCities, deriveDefaultPlaces, encodeCitiesModule, encodeDefaultPlacesModule, parseDump, sizeForThreshold } from "./geonames.mjs";

// The dump and threshold the shipped files are built from, chosen by measurement (--measure):
// the smallest multiple of 1000 for which cities.mjs stays within MAX_BYTES.
const DUMP = "cities15000";
const THRESHOLD = 20000;
const MAX_BYTES = 1000000;
const BASE_URL = "https://download.geonames.org/export/dump/";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const scratch = join(root, ".scratch", "geonames");
const dataDir = join(root, "package", "contents", "data");

function fail(message) {
    console.error(`build-places: FAIL: ${message}`);
    process.exit(1);
}

function option(name, fallback) {
    const i = process.argv.indexOf(name);
    return i >= 0 && i + 1 < process.argv.length ? process.argv[i + 1] : fallback;
}

// The one file of a ZIP archive whose name is `name`: reads the end-of-central-directory
// record, the central directory entry and the local header, then inflates (method 8) or
// copies (method 0) the data and checks its CRC-32. Anything else fails.
function unzipEntry(zip, name) {
    let eocd = -1;
    for (let i = zip.length - 22; i >= Math.max(0, zip.length - 22 - 65535); i--) {
        if (zip.readUInt32LE(i) === 0x06054b50) { eocd = i; break; }
    }
    if (eocd < 0) fail("not a ZIP file (no end of central directory)");
    const entries = zip.readUInt16LE(eocd + 10);
    let p = zip.readUInt32LE(eocd + 16);
    for (let n = 0; n < entries; n++) {
        if (zip.readUInt32LE(p) !== 0x02014b50) fail("malformed ZIP central directory");
        const method = zip.readUInt16LE(p + 10);
        const crc = zip.readUInt32LE(p + 16);
        const compressed = zip.readUInt32LE(p + 20);
        const size = zip.readUInt32LE(p + 24);
        const nameLength = zip.readUInt16LE(p + 28), extraLength = zip.readUInt16LE(p + 30), commentLength = zip.readUInt16LE(p + 32);
        const local = zip.readUInt32LE(p + 42);
        const entryName = zip.toString("utf8", p + 46, p + 46 + nameLength);
        p += 46 + nameLength + extraLength + commentLength;
        if (entryName !== name) continue;
        if (zip.readUInt32LE(local) !== 0x04034b50) fail("malformed ZIP local header");
        const start = local + 30 + zip.readUInt16LE(local + 26) + zip.readUInt16LE(local + 28);
        const raw = zip.subarray(start, start + compressed);
        let data;
        if (method === 8) data = inflateRawSync(raw);
        else if (method === 0) data = Buffer.from(raw);
        else fail(`unsupported ZIP compression method ${method}`);
        if (data.length !== size || crc32(data) !== crc) fail(`${name}: size or CRC-32 mismatch`);
        return data;
    }
    fail(`${name} not found in the archive`);
}

async function dumpBytes(dump) {
    mkdirSync(scratch, { recursive: true });
    const path = join(scratch, `${dump}.zip`);
    if (!existsSync(path)) {
        const url = `${BASE_URL}${dump}.zip`;
        console.log(`build-places: downloading ${url}`);
        const response = await fetch(url);
        if (!response.ok) fail(`${url}: HTTP ${response.status}`);
        writeFileSync(path, Buffer.from(await response.arrayBuffer()));
    } else {
        console.log(`build-places: using ${path}`);
    }
    return readFileSync(path);
}

const dump = option("--dump", DUMP);
const threshold = Number(option("--threshold", String(THRESHOLD)));
if (!/^[A-Za-z0-9]+$/.test(dump)) fail(`invalid dump name ${dump}`);
if (!Number.isInteger(threshold) || threshold < 0) fail(`invalid threshold ${threshold}`);

const zip = await dumpBytes(dump);
const sha256 = createHash("sha256").update(zip).digest("hex");
console.log(`build-places: ${dump}.zip SHA-256 ${sha256} (${zip.length} bytes)`);
const rows = parseDump(unzipEntry(zip, `${dump}.txt`).toString("utf8"));
console.log(`build-places: ${rows.length} rows`);
const meta = { url: `${BASE_URL}${dump}.zip`, dump: `${dump}.zip`, sha256, threshold };

if (process.argv.includes("--measure")) {
    const minimum = Math.min(...rows.map((row) => row.population));
    for (let t = Math.ceil(minimum / 1000) * 1000; t <= 100000; t += 1000) {
        const size = sizeForThreshold(rows, t, meta);
        console.log(`build-places: threshold ${size.threshold}: ${size.count} cities, ${size.bytes} bytes${size.bytes <= MAX_BYTES ? "" : " (over " + MAX_BYTES + ")"}`);
        if (size.bytes <= MAX_BYTES) break;
    }
    process.exit(0);
}

const cities = deriveCities(rows, threshold);
const citiesModule = encodeCitiesModule(cities, meta);
const bytes = Buffer.byteLength(citiesModule, "utf8");
if (bytes > MAX_BYTES) fail(`cities.mjs would be ${bytes} bytes, over ${MAX_BYTES}; raise the threshold`);
const placesModule = encodeDefaultPlacesModule(deriveDefaultPlaces(rows), meta);
mkdirSync(dataDir, { recursive: true });
writeFileSync(join(dataDir, "cities.mjs"), citiesModule);
writeFileSync(join(dataDir, "default-places.mjs"), placesModule);
console.log(`build-places: wrote package/contents/data/cities.mjs: threshold ${threshold}, ${cities.length} cities, ${bytes} bytes`);
console.log(`build-places: wrote package/contents/data/default-places.mjs: ${Buffer.byteLength(placesModule, "utf8")} bytes`);
