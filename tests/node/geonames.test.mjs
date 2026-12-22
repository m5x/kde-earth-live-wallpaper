// SPDX-License-Identifier: MIT
// Checks of tools/geonames.mjs on a small synthetic dump (tests/node/fixtures/geonames-sample.txt,
// GeoNames' 19-column format, authored for this test) with synthetic alternate names
// (geonames-alternate-names-sample.txt, 10 columns) and country languages
// (geonames-country-info-sample.txt): the threshold filter, the kept fields, 2-decimal
// rounding, the omitted ASCII name, the order, the selection of local alternate names, an
// encoded module that imports and round-trips through citysearch.mjs parseCities, and the
// time-zone and region tables. Also checks the shipped data files: size, source record, and
// well-formed rows with distinct alternate names.
import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

import * as geonames from "../../tools/geonames.mjs";
import { fold, parseCities } from "../../package/contents/ui/citysearch.mjs";
import * as shippedCities from "../../package/contents/data/cities.mjs";
import * as shippedPlaces from "../../package/contents/data/default-places.mjs";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const rows = geonames.parseDump(readFileSync(join(root, "tests/node/fixtures/geonames-sample.txt"), "utf8"));
const META = { url: "https://download.geonames.org/export/dump/sample.zip", dump: "sample.zip", sha256: "0".repeat(64), threshold: 20000 };
const ALTERNATES_META = {
    url: "https://download.geonames.org/export/dump/alternateNamesV2.zip", dump: "alternateNamesV2.zip", sha256: "1".repeat(64),
    languagesUrl: "https://download.geonames.org/export/dump/countryInfo.txt", languagesSha256: "2".repeat(64), threshold: 20000,
};
const alternateRows = readFileSync(join(root, "tests/node/fixtures/geonames-alternate-names-sample.txt"), "utf8")
    .split("\n").map((line, i) => geonames.parseAlternateNameLine(line, i + 1)).filter((row) => row !== null);
const alternates = new Map();
for (const row of alternateRows) {
    if (!alternates.has(row.geonameid))
        alternates.set(row.geonameid, []);
    alternates.get(row.geonameid).push(row);
}
const languages = geonames.parseCountryLanguages(readFileSync(join(root, "tests/node/fixtures/geonames-country-info-sample.txt"), "utf8"));
const NAMES = { threshold: 20000, alternates, languages };

test("the dump parser reads the 19 columns", () => {
    assert.equal(rows.length, 12);
    assert.deepEqual(rows[0], {
        geonameid: 3067696, name: "Praha", asciiName: "Praha", lat: 50.08804, lon: 14.42076, country: "CZ",
        population: 1165581, timeZone: "Europe/Prague",
    });
    assert.throws(() => geonames.parseDump("1\tonly\tthree\n"), /3 columns/);
    assert.throws(() => geonames.parseDump(["x", "N", "N", "", "1", "2", "P", "PPL", "CZ", "", "", "", "", "", "5", "", "", "Z", "d"].join("\t")), /geonameid/);
});

test("deriveCities filters by threshold, keeps seven fields, rounds and orders", () => {
    const cities = geonames.deriveCities(rows, 20000);
    assert.equal(cities.length, 10, "Smallville (19 999) and Tiny (15 000) are below the threshold");
    for (const city of cities) {
        assert.deepEqual(Object.keys(city), ["name", "asciiName", "country", "lat", "lon", "population", "alternateNames"]);
        assert.deepEqual(city.alternateNames, [], "no alternate names without names");
    }
    assert.deepEqual(cities.map((c) => c.name), ["São Paulo", "Warszawa", "München", "Praha", "Łódź", "Brno", "Zürich",
        "Back\\slash \"Quote\" `tick` ${x}", "Equalton", "Sametown"]);
    const lodz = cities.find((c) => c.name === "Łódź");
    assert.deepEqual(lodz, { name: "Łódź", asciiName: "Lodz", country: "PL", lat: 51.75, lon: 19.47, population: 768755, alternateNames: [] });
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

test("the alternate-name and country-info parsers", () => {
    assert.equal(alternateRows.length, 23);
    assert.deepEqual(alternateRows[2], {
        id: 11, geonameid: 2657896, language: "it", name: "Zurigo", preferred: true, short: false, colloquial: false,
        historic: false, from: "", to: "",
    });
    assert.equal(alternateRows.find((row) => row.id === 14).colloquial, true);
    assert.equal(alternateRows.find((row) => row.id === 15).historic, true);
    assert.equal(alternateRows.find((row) => row.id === 17).to, "1900");
    assert.equal(geonames.parseAlternateNameLine("", 1), null);
    assert.equal(geonames.parseAlternateNameLine("\r", 1), null);
    assert.equal(geonames.parseAlternateNameLine("1\t2\tde\tX\t\t\t\t\t\t\r", 1).to, "", "a trailing CR is stripped");
    assert.throws(() => geonames.parseAlternateNameLine("1\t2\tde\tX\t\t\t\t\t", 7), /line 7: 9 columns/);
    assert.throws(() => geonames.parseAlternateNameLine("x\t2\tde\tX\t\t\t\t\t\t", 8), /line 8: .*not a number/);
    assert.deepEqual(languages, {
        AU: ["en"], BR: ["pt", "es", "en", "fr"], CH: ["de", "fr", "it", "rm"], CZ: ["cs", "sk"], DE: ["de"], PL: ["pl"],
    }, "comment and blank lines skipped, region suffixes and empty entries dropped, duplicates removed");
    assert.throws(() => geonames.parseCountryLanguages("# comment\nCZ\tCZE\tcs\n"), /line 2: 3 columns/);
    assert.equal(geonames.isLatinScript("Hlavní město Praha"), true);
    assert.equal(geonames.isLatinScript("Marg`ilon"), true);
    assert.equal(geonames.isLatinScript("Эквалтон"), false);
    assert.equal(geonames.isLatinScript("Praha Прага"), false);
    assert.equal(geonames.isLatinScript("123"), false, "no letter");
});

test("selectAlternateNames keeps local Latin names, distinct after folding, in alternateNameId order", () => {
    const named = new Map(geonames.deriveCities(rows, 20000, NAMES).map((c) => [c.name, c.alternateNames]));
    // Zürich (CH: de, fr, it, rm): Zurigo (it) and Turitg (rm) in id order, Zuerich (de-CH → de);
    // dropped: Zurik (en), Zurich (fr, folds to the ASCII name), Züri (colloquial), Turicum
    // (historic), Zurigo Vecchia (to date), Zurigò (folds to Zurigo), no language, link.
    assert.deepEqual(named.get("Zürich"), ["Zurigo", "Turitg", "Zuerich"]);
    // Praha (CZ: cs, sk): Prag (de) is foreign, Praha (sk) folds to the name.
    assert.deepEqual(named.get("Praha"), ["Hlavní město Praha"]);
    assert.deepEqual(named.get("Brno"), ["Brno-město"]);
    // Equalton (AU: en): the Cyrillic name is dropped, en-AU counts as en.
    assert.deepEqual(named.get("Equalton"), ["Equal Town"]);
    // München: Muenchen folds to the ASCII name.
    assert.deepEqual(named.get("München"), ["Minga"]);
    assert.deepEqual(named.get("São Paulo"), [], "colloquial");
    assert.deepEqual(named.get("Back\\slash \"Quote\" `tick` ${x}"), ["Rück\\strich `tick` ${y}"]);
    assert.deepEqual(named.get("Warszawa"), []);
    assert.equal([...named.values()].flat().includes("Nowhere"), false, "a geonameid not in the list is ignored");
    assert.equal([...named.values()].flat().includes("Winzig"), false, "Tiny is below the city threshold");
    // The names threshold: Brno (379 527) keeps its name at 20 000, not at 400 000.
    const high = new Map(geonames.deriveCities(rows, 20000, Object.assign({}, NAMES, { threshold: 400000 })).map((c) => [c.name, c.alternateNames]));
    assert.deepEqual(high.get("Brno"), []);
    assert.deepEqual(high.get("Praha"), ["Hlavní město Praha"]);
    assert.deepEqual(high.get("Equalton"), []);
    // The rows of one geonameid are used in alternateNameId order whatever their file order.
    const zurich = rows.find((r) => r.geonameid === 2657896);
    assert.deepEqual(geonames.selectAlternateNames(zurich, alternates.get(2657896).slice().reverse(), languages), ["Zurigo", "Turitg", "Zuerich"]);
    assert.deepEqual(geonames.selectAlternateNames(zurich, alternates.get(2657896), {}), [], "a country without languages");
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

test("the encoded city module with alternate names: columns, SOURCE counts, size and round trip", async () => {
    const cities = geonames.deriveCities(rows, 20000, NAMES);
    const meta = Object.assign({}, META, { alternates: ALTERNATES_META });
    const text = geonames.encodeCitiesModule(cities, meta);
    assert.equal(text, geonames.encodeCitiesModule(geonames.deriveCities(rows, 20000, NAMES), meta), "deterministic");
    assert.ok(text.includes("alternateNamesV2.zip") && text.includes(ALTERNATES_META.sha256) && text.includes(ALTERNATES_META.languagesSha256),
        "the header names both extra files and their SHA-256");
    const warszawa = cities.find((c) => c.name === "Warszawa");
    assert.equal(geonames.encodeCityLine(warszawa).split("\t").length, 6, "a city without alternate names keeps six columns");
    assert.equal(geonames.encodeCityLine(cities.find((c) => c.name === "Zürich")).split("\t").slice(6).join("|"), "Zurigo|Turitg|Zuerich");
    const dir = join(root, "build", "scratch", "node-geonames");
    mkdirSync(dir, { recursive: true });
    const path = join(dir, "cities-alternates-sample.mjs");
    writeFileSync(path, text);
    const module = await import(pathToFileURL(path).href + "?t=" + Date.now());
    assert.deepEqual(module.SOURCE.alternates, Object.assign({}, ALTERNATES_META, { cities: 6, names: 8 }));
    assert.equal(module.SOURCE.count, 10);
    const parsed = parseCities(module.CITIES);
    assert.deepEqual(parsed, cities.map((c) => Object.assign({}, c, { asciiName: c.asciiName === "" ? c.name : c.asciiName })));
    assert.deepEqual(parsed.find((c) => c.country === "CH" && c.population === 50000).alternateNames, ["Rück\\strich `tick` ${y}"]);
    const size = geonames.sizeForThreshold(rows, 20000, meta, NAMES);
    assert.deepEqual(size, { threshold: 20000, count: 10, namedCities: 6, names: 8, bytes: Buffer.byteLength(text, "utf8") });
    const high = geonames.sizeForThreshold(rows, 20000, meta, Object.assign({}, NAMES, { threshold: 400000 }));
    assert.equal(high.namedCities, 2, "Praha and München");
    assert.ok(high.bytes < size.bytes);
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

test("the shipped city list: at most 1 000 000 bytes, its sources recorded, well-formed rows and distinct alternate names", () => {
    const path = join(root, "package/contents/data/cities.mjs");
    const bytes = statSync(path).size;
    assert.ok(bytes <= 1000000, `cities.mjs is ${bytes} bytes`);
    const source = shippedCities.SOURCE;
    assert.match(source.dump, /^cities\d+\.zip$/);
    assert.match(source.sha256, /^[0-9a-f]{64}$/);
    assert.equal(source.license, "CC BY 4.0");
    const text = readFileSync(path, "utf8");
    assert.ok(text.includes(source.dump) && text.includes(source.sha256), "the header names the dump and its SHA-256");
    const alternates = source.alternates;
    assert.equal(alternates.dump, "alternateNamesV2.zip");
    for (const sha of [alternates.sha256, alternates.languagesSha256]) {
        assert.match(sha, /^[0-9a-f]{64}$/);
        assert.ok(text.includes(sha), "the header names the extra file's SHA-256");
    }
    assert.ok(alternates.threshold >= source.threshold);
    const lines = shippedCities.CITIES.split("\n");
    assert.equal(lines.length, source.count);
    let previous = Infinity, named = 0, names = 0;
    for (const line of lines) {
        const f = line.split("\t");
        assert.ok(f.length >= 6, line);
        if (f.length > 6) {
            assert.ok(Number(f[5]) >= alternates.threshold, `alternate names below the names threshold: ${line}`);
            named++;
            names += f.length - 6;
            const seen = new Set([fold(f[0]), fold(f[1] === "" ? f[0] : f[1])]);
            for (const alternate of f.slice(6)) {
                assert.ok(alternate !== "" && !/[\t\r]/.test(alternate), line);
                assert.ok(!seen.has(fold(alternate)), `${alternate} is not distinct after folding: ${line}`);
                seen.add(fold(alternate));
            }
        }
        const lat = Number(f[3]), lon = Number(f[4]), population = Number(f[5]);
        assert.ok(f[0] !== "" && /^[A-Z]{2}$/.test(f[2]), line);
        assert.ok(Number.isFinite(lat) && lat >= -90 && lat <= 90, line);
        assert.ok(Number.isFinite(lon) && lon >= -180 && lon <= 180, line);
        assert.ok(Number.isInteger(population) && population >= source.threshold && population <= previous, line);
        previous = population;
    }
    assert.equal(alternates.cities, named);
    assert.equal(alternates.names, names);
    console.log(`geonames: shipped cities.mjs: ${source.dump}, threshold ${source.threshold}, ${source.count} cities, `
        + `names threshold ${alternates.threshold}, ${named} cities with ${names} names, ${bytes} bytes`);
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
