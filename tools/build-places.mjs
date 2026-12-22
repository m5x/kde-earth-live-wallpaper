// SPDX-License-Identifier: MIT
// Builds the shipped place data from GeoNames files (docs/place.md):
//
//     nix develop --command node tools/build-places.mjs            # write both data files
//     nix develop --command node tools/build-places.mjs --measure  # sizes per threshold
//
// Options: --dump <name> (default DUMP below), --threshold <n> (default THRESHOLD below),
// --names-threshold <n> (default NAMES_THRESHOLD below).
// --measure prints the city count and the size of cities.mjs without alternate names for each
// multiple of 1000 from the dump's smallest population up to the first threshold whose file
// fits MAX_BYTES; then, for --threshold, the cities with alternate names, the names and the
// size for each names threshold from --threshold upward in steps of 5000 up to the first whose
// file fits MAX_BYTES.
// Inputs, from https://download.geonames.org/export/dump/ into the git-ignored
// .scratch/geonames/ (a file already there is reused, so the outputs can be rebuilt from the
// same bytes; the SHA-256 and size of each are printed):
// - <dump>.zip, the cities dump (<dump>.txt);
// - alternateNamesV2.zip (alternateNamesV2.txt), the alternate names with language codes,
//   about 205 MB to download and 787 MB inflated; it is read in newline-aligned chunks, never
//   as one string (it exceeds V8's string length limit), and the build peaks at about 2 GB RSS;
// - countryInfo.txt, the languages of each country.
// Writes package/contents/data/cities.mjs and package/contents/data/default-places.mjs. The
// same input bytes always give byte-identical outputs. Node built-ins only.
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { crc32, inflateRawSync } from "node:zlib";

import {
    deriveCities, deriveDefaultPlaces, encodeCitiesModule, encodeDefaultPlacesModule, parseAlternateNameLine, parseCountryLanguages,
    parseDump, sizeForThreshold,
} from "./geonames.mjs";

// The dump and thresholds the shipped files are built from, chosen by measurement (--measure).
// THRESHOLD: the smallest multiple of 1000 for which cities.mjs without alternate names stays
// within MAX_BYTES. NAMES_THRESHOLD: the smallest multiple of 5000 at or above THRESHOLD for
// which cities.mjs with alternate names stays within MAX_BYTES (city coverage comes first).
const DUMP = "cities15000";
const THRESHOLD = 20000;
const NAMES_THRESHOLD = 55000;
const MAX_BYTES = 1000000;
const ALTERNATES = "alternateNamesV2";
const COUNTRY_INFO = "countryInfo.txt";
// Size of the slices alternateNamesV2.txt is decoded in (each ends after its last newline).
const CHUNK_BYTES = 16 * 1024 * 1024;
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

// The bytes of the GeoNames file `name` (a plain file name) in .scratch/geonames/, downloaded
// from BASE_URL first when it is not there; prints its SHA-256 and size. { bytes, sha256, url }.
async function geonamesFile(name) {
    if (!/^[A-Za-z0-9.]+$/.test(name) || name.startsWith(".")) fail(`invalid GeoNames file name ${name}`);
    mkdirSync(scratch, { recursive: true });
    const path = join(scratch, name);
    const url = `${BASE_URL}${name}`;
    if (!existsSync(path)) {
        console.log(`build-places: downloading ${url}`);
        const response = await fetch(url);
        if (!response.ok) fail(`${url}: HTTP ${response.status}`);
        writeFileSync(path, Buffer.from(await response.arrayBuffer()));
    } else {
        console.log(`build-places: using ${path}`);
    }
    const bytes = readFileSync(path);
    const sha256 = createHash("sha256").update(bytes).digest("hex");
    console.log(`build-places: ${name} SHA-256 ${sha256} (${bytes.length} bytes)`);
    return { bytes, sha256, url };
}

// The alternate-name rows of the geonameids in `ids`, grouped by geonameid, from the
// alternateNamesV2.txt bytes. The text is decoded in slices of about CHUNK_BYTES that end
// after a newline, so no string ever holds the whole file.
function alternatesFor(data, ids) {
    const alternates = new Map();
    let lineNumber = 0, lines = 0;
    for (let start = 0; start < data.length;) {
        let end = Math.min(start + CHUNK_BYTES, data.length);
        if (end < data.length) {
            const newline = data.lastIndexOf(0x0a, end - 1);
            if (newline < start) fail(`${ALTERNATES}.txt: a line longer than ${CHUNK_BYTES} bytes at byte ${start}`);
            end = newline + 1;
        }
        const slice = data.toString("utf8", start, end).split("\n");
        // A slice that ends with "\n" splits into a trailing "" that is not a line of the file.
        if (data[end - 1] === 0x0a) slice.pop();
        for (const line of slice) {
            lineNumber++;
            let row;
            try {
                row = parseAlternateNameLine(line, lineNumber);
            } catch (error) {
                fail(error.message);
            }
            if (row === null) continue;
            lines++;
            if (!ids.has(row.geonameid)) continue;
            if (!alternates.has(row.geonameid)) alternates.set(row.geonameid, []);
            alternates.get(row.geonameid).push(row);
        }
        start = end;
    }
    console.log(`build-places: ${lines} alternate names; ${[...alternates.values()].reduce((n, a) => n + a.length, 0)} of them, of ${alternates.size} cities, kept for selection`);
    return alternates;
}

const dump = option("--dump", DUMP);
const threshold = Number(option("--threshold", String(THRESHOLD)));
const namesThreshold = Number(option("--names-threshold", String(NAMES_THRESHOLD)));
if (!/^[A-Za-z0-9]+$/.test(dump)) fail(`invalid dump name ${dump}`);
if (!Number.isInteger(threshold) || threshold < 0) fail(`invalid threshold ${threshold}`);
if (!Number.isInteger(namesThreshold) || namesThreshold < 0) fail(`invalid names threshold ${namesThreshold}`);

const cityFile = await geonamesFile(`${dump}.zip`);
const rows = parseDump(unzipEntry(cityFile.bytes, `${dump}.txt`).toString("utf8"));
console.log(`build-places: ${rows.length} rows`);
const alternatesFile = await geonamesFile(`${ALTERNATES}.zip`);
const countryFile = await geonamesFile(COUNTRY_INFO);
let languages;
try {
    languages = parseCountryLanguages(countryFile.bytes.toString("utf8"));
} catch (error) {
    fail(error.message);
}
const ids = new Set(rows.filter((row) => row.population >= threshold).map((row) => row.geonameid));
const alternates = alternatesFor(unzipEntry(alternatesFile.bytes, `${ALTERNATES}.txt`), ids);
alternatesFile.bytes = null;
const meta = {
    url: cityFile.url, dump: `${dump}.zip`, sha256: cityFile.sha256, threshold,
    alternates: {
        url: alternatesFile.url, dump: `${ALTERNATES}.zip`, sha256: alternatesFile.sha256,
        languagesUrl: countryFile.url, languagesSha256: countryFile.sha256, threshold: namesThreshold,
    },
};
const fits = (size) => size.bytes <= MAX_BYTES ? "fits" : "over " + MAX_BYTES;

if (process.argv.includes("--measure")) {
    const minimum = Math.min(...rows.map((row) => row.population));
    for (let t = Math.ceil(minimum / 1000) * 1000; t <= 100000; t += 1000) {
        const size = sizeForThreshold(rows, t, { url: meta.url, dump: meta.dump, sha256: meta.sha256 });
        console.log(`build-places: threshold ${size.threshold}: ${size.count} cities, ${size.bytes} bytes (${fits(size)})`);
        if (size.bytes <= MAX_BYTES) break;
    }
    for (let n = Math.ceil(threshold / 5000) * 5000; n <= 10000000; n += 5000) {
        const size = sizeForThreshold(rows, threshold, meta, { threshold: n, alternates, languages });
        console.log(`build-places: threshold ${threshold}, names threshold ${n}: ${size.namedCities} cities with names, ${size.names} names, ${size.bytes} bytes (${fits(size)})`);
        if (size.bytes <= MAX_BYTES) break;
    }
    console.log(`build-places: peak RSS ${Math.round(process.resourceUsage().maxRSS / 1024)} MB`);
    process.exit(0);
}

const cities = deriveCities(rows, threshold, { threshold: namesThreshold, alternates, languages });
const citiesModule = encodeCitiesModule(cities, meta);
const bytes = Buffer.byteLength(citiesModule, "utf8");
if (bytes > MAX_BYTES)
    fail(`cities.mjs would be ${bytes} bytes, over ${MAX_BYTES}, with threshold ${threshold} and names threshold ${namesThreshold}; raise the names threshold (--measure)`);
const placesModule = encodeDefaultPlacesModule(deriveDefaultPlaces(rows), meta);
mkdirSync(dataDir, { recursive: true });
writeFileSync(join(dataDir, "cities.mjs"), citiesModule);
writeFileSync(join(dataDir, "default-places.mjs"), placesModule);
const named = cities.filter((c) => c.alternateNames.length > 0);
console.log(`build-places: wrote package/contents/data/cities.mjs: threshold ${threshold}, ${cities.length} cities, names threshold ${namesThreshold}, `
    + `${named.length} cities with ${named.reduce((n, c) => n + c.alternateNames.length, 0)} names, ${bytes} bytes`);
console.log(`build-places: wrote package/contents/data/default-places.mjs: ${Buffer.byteLength(placesModule, "utf8")} bytes`);
console.log(`build-places: peak RSS ${Math.round(process.resourceUsage().maxRSS / 1024)} MB`);
