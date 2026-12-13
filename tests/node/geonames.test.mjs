// SPDX-License-Identifier: MIT
// Checks of tools/geonames.mjs on a small synthetic dump (tests/node/fixtures/geonames-sample.txt,
// GeoNames' 19-column format, authored for this test): the threshold filter, the six kept
// fields, 2-decimal rounding, the omitted ASCII name, the order, an encoded module that imports
// and round-trips through citysearch.mjs parseCities, and the time-zone and region tables.
// Also checks the shipped data files: size, source record, and well-formed rows.
import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

import * as geonames from "../../tools/geonames.mjs";
import { parseCities } from "../../package/contents/ui/citysearch.mjs";
import * as shippedCities from "../../package/contents/data/cities.mjs";
import * as shippedPlaces from "../../package/contents/data/default-places.mjs";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const rows = geonames.parseDump(readFileSync(join(root, "tests/node/fixtures/geonames-sample.txt"), "utf8"));
const META = { url: "https://download.geonames.org/export/dump/sample.zip", dump: "sample.zip", sha256: "0".repeat(64), threshold: 20000 };

test("the dump parser reads the 19 columns", () => {
    assert.equal(rows.length, 12);
    assert.deepEqual(rows[0], {
        geonameid: 3067696, name: "Praha", asciiName: "Praha", lat: 50.08804, lon: 14.42076, country: "CZ",
        population: 1165581, timeZone: "Europe/Prague",
    });
    assert.throws(() => geonames.parseDump("1\tonly\tthree\n"), /3 columns/);
    assert.throws(() => geonames.parseDump(["x", "N", "N", "", "1", "2", "P", "PPL", "CZ", "", "", "", "", "", "5", "", "", "Z", "d"].join("\t")), /geonameid/);
});

test("deriveCities filters by threshold, keeps six fields, rounds and orders", () => {
    const cities = geonames.deriveCities(rows, 20000);
    assert.equal(cities.length, 10, "Smallville (19 999) and Tiny (15 000) are below the threshold");
    for (const city of cities)
        assert.deepEqual(Object.keys(city), ["name", "asciiName", "country", "lat", "lon", "population"]);
    assert.deepEqual(cities.map((c) => c.name), ["São Paulo", "Warszawa", "München", "Praha", "Łódź", "Brno", "Zürich",
        "Back\\slash \"Quote\" `tick` ${x}", "Equalton", "Sametown"]);
    const lodz = cities.find((c) => c.name === "Łódź");
    assert.deepEqual(lodz, { name: "Łódź", asciiName: "Lodz", country: "PL", lat: 51.75, lon: 19.47, population: 768755 });
    const praha = cities.find((c) => c.name === "Praha");
    assert.equal(praha.asciiName, "", "the ASCII name is omitted when equal");
    assert.equal(praha.lat, 50.09);
    assert.equal(praha.lon, 14.42);
    const odd = cities.find((c) => c.population === 50000);
    assert.equal(odd.lat, 10);
    // Number.prototype.toFixed rounds the binary value: −20.005 is stored as −20.00499….
    assert.equal(odd.lon, -20);
    // Equal populations: the lower geonameid first.
    assert.ok(cities.indexOf(cities.find((c) => c.name === "Equalton")) < cities.indexOf(cities.find((c) => c.name === "Sametown")));
    assert.equal(geonames.round2(-0.001), 0);
    assert.ok(Object.is(geonames.round2(-0.001), 0));
});

test("the encoded city module imports and round-trips through parseCities", async () => {
    const cities = geonames.deriveCities(rows, 20000);
    const text = geonames.encodeCitiesModule(cities, META);
    assert.equal(text, geonames.encodeCitiesModule(geonames.deriveCities(rows, 20000), META), "deterministic");
    const dir = join(root, "build", "scratch", "node-geonames");
    mkdirSync(dir, { recursive: true });
    const path = join(dir, "cities-sample.mjs");
    writeFileSync(path, text);
    const module = await import(pathToFileURL(path).href + "?t=" + Date.now());
    assert.deepEqual(module.SOURCE, {
        url: META.url, dump: "sample.zip", sha256: META.sha256, threshold: 20000, count: 10, license: "CC BY 4.0", credit: geonames.CREDIT,
    });
    const parsed = parseCities(module.CITIES);
    assert.deepEqual(parsed, cities.map((c) => Object.assign({}, c, { asciiName: c.asciiName === "" ? c.name : c.asciiName })));
    assert.equal(parsed[7].name, "Back\\slash \"Quote\" `tick` ${x}");
    assert.equal(geonames.sizeForThreshold(rows, 20000, META).bytes, Buffer.byteLength(text, "utf8"));
    assert.equal(geonames.sizeForThreshold(rows, 20000, META).count, 10);
});

test("the default-place table: most populous city per time zone and per country, ties by geonameid", async () => {
    const tables = geonames.deriveDefaultPlaces(rows);
    assert.deepEqual(tables.TIME_ZONES, {
        "America/Sao_Paulo": ["São Paulo", "BR", -23.55, -46.64],
        "Australia/Perth": ["Smallville", "AU", 0.01, -0.01],
        "Australia/Sydney": ["Equalton", "AU", -33.33, 151.2],
        "Europe/Berlin": ["München", "DE", 48.14, 11.58],
        "Europe/Prague": ["Praha", "CZ", 50.09, 14.42],
        "Europe/Warsaw": ["Warszawa", "PL", 52.23, 21.01],
        "Europe/Zurich": ["Zürich", "CH", 47.37, 8.55],
    });
    assert.deepEqual(tables.REGIONS, {
        AU: ["Equalton", "AU", -33.33, 151.2],
        BR: ["São Paulo", "BR", -23.55, -46.64],
        CH: ["Zürich", "CH", 47.37, 8.55],
        CZ: ["Praha", "CZ", 50.09, 14.42],
        DE: ["München", "DE", 48.14, 11.58],
        PL: ["Warszawa", "PL", 52.23, 21.01],
    });
    const dir = join(root, "build", "scratch", "node-geonames");
    mkdirSync(dir, { recursive: true });
    const path = join(dir, "default-places-sample.mjs");
    writeFileSync(path, geonames.encodeDefaultPlacesModule(tables, META));
    const module = await import(pathToFileURL(path).href + "?t=" + Date.now());
    assert.deepEqual(module.TIME_ZONES, tables.TIME_ZONES);
    assert.deepEqual(module.REGIONS, tables.REGIONS);
    assert.equal(module.SOURCE.timeZones, 7);
    assert.equal(module.SOURCE.regions, 6);
});

test("the shipped city list: at most 1 000 000 bytes, its source recorded, six fields per row", () => {
    const path = join(root, "package/contents/data/cities.mjs");
    const bytes = statSync(path).size;
    assert.ok(bytes <= 1000000, `cities.mjs is ${bytes} bytes`);
    const source = shippedCities.SOURCE;
    assert.match(source.dump, /^cities\d+\.zip$/);
    assert.match(source.sha256, /^[0-9a-f]{64}$/);
    assert.equal(source.license, "CC BY 4.0");
    const text = readFileSync(path, "utf8");
    assert.ok(text.includes(source.dump) && text.includes(source.sha256), "the header names the dump and its SHA-256");
    const lines = shippedCities.CITIES.split("\n");
    assert.equal(lines.length, source.count);
    let previous = Infinity;
    for (const line of lines) {
        const f = line.split("\t");
        assert.equal(f.length, 6, line);
        const lat = Number(f[3]), lon = Number(f[4]), population = Number(f[5]);
        assert.ok(f[0] !== "" && /^[A-Z]{2}$/.test(f[2]), line);
        assert.ok(Number.isFinite(lat) && lat >= -90 && lat <= 90, line);
        assert.ok(Number.isFinite(lon) && lon >= -180 && lon <= 180, line);
        assert.ok(Number.isInteger(population) && population >= source.threshold && population <= previous, line);
        previous = population;
    }
    console.log(`geonames: shipped cities.mjs: ${source.dump}, threshold ${source.threshold}, ${source.count} cities, ${bytes} bytes`);
});

test("the shipped default-place table names the same dump and has well-formed entries", () => {
    assert.equal(shippedPlaces.SOURCE.dump, shippedCities.SOURCE.dump);
    assert.equal(shippedPlaces.SOURCE.sha256, shippedCities.SOURCE.sha256);
    for (const table of [shippedPlaces.TIME_ZONES, shippedPlaces.REGIONS]) {
        for (const [key, entry] of Object.entries(table)) {
            assert.equal(entry.length, 4, key);
            assert.ok(typeof entry[0] === "string" && entry[0] !== "", key);
            assert.match(entry[1], /^[A-Z]{2}$/, key);
            assert.ok(Number.isFinite(entry[2]) && entry[2] >= -90 && entry[2] <= 90, key);
            assert.ok(Number.isFinite(entry[3]) && entry[3] >= -180 && entry[3] <= 180, key);
        }
    }
});
