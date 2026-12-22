// SPDX-License-Identifier: MIT
// Pure derivation of the shipped place data from GeoNames files: parsing the cities dump's
// rows, the alternate names and the country languages, the city list
// (package/contents/data/cities.mjs) with the local alternate names of its larger cities, the
// time-zone and region table (package/contents/data/default-places.mjs), their encoding as ES
// modules and their sizes. No I/O; tools/build-places.mjs reads the files and writes the
// outputs. See docs/place.md.
//
// Formats (https://download.geonames.org/export/dump/readme.txt), all UTF-8, one record per
// line, tab-separated:
// - cities dump, 19 columns: geonameid, name, asciiname, alternatenames, latitude, longitude,
//   feature class, feature code, country code, cc2, admin1 code, admin2 code, admin3 code,
//   admin4 code, population, elevation, dem, timezone, modification date;
// - alternateNamesV2.txt, 10 columns: alternateNameId, geonameid, isolanguage, alternate name,
//   isPreferredName, isShortName, isColloquial, isHistoric, from, to (flags "1" or empty);
// - countryInfo.txt: "#" comment lines, then one country per line; column 1 is the ISO code,
//   column 16 the comma-separated languages (e.g. "de-CH,fr-CH,it-CH,rm").

import { fold } from "../package/contents/ui/citysearch.mjs";

export const COLUMNS = 19;
export const ALTERNATE_COLUMNS = 10;
export const LICENSE = "CC BY 4.0";
export const CREDIT = "Contains data from GeoNames (https://www.geonames.org), licensed under CC BY 4.0 "
    + "(https://creativecommons.org/licenses/by/4.0/), modified.";

/**
 * The rows of a dump text: { geonameid, name, asciiName, lat, lon, country, population,
 * timeZone } per line. Fails on a line that does not have 19 columns or whose numbers do not
 * parse, naming the line.
 */
export function parseDump(text) {
    const rows = [];
    const lines = text.split("\n");
    for (let i = 0; i < lines.length; i++) {
        const line = lines[i].replace(/\r$/, "");
        if (line === "")
            continue;
        const f = line.split("\t");
        if (f.length !== COLUMNS)
            throw new Error(`dump line ${i + 1}: ${f.length} columns, expected ${COLUMNS}`);
        const row = {
            geonameid: Number(f[0]),
            name: f[1],
            asciiName: f[2],
            lat: Number(f[4]),
            lon: Number(f[5]),
            country: f[8],
            population: f[14] === "" ? 0 : Number(f[14]),
            timeZone: f[17],
        };
        for (const [key, column] of [["geonameid", 0], ["lat", 4], ["lon", 5], ["population", 14]]) {
            if (!Number.isFinite(row[key]) || (column !== 14 && f[column].trim() === ""))
                throw new Error(`dump line ${i + 1}: ${key} is not a number`);
        }
        if (row.name === "" || /[\t\n\r]/.test(row.name))
            throw new Error(`dump line ${i + 1}: empty or malformed name`);
        rows.push(row);
    }
    return rows;
}

/**
 * One line of alternateNamesV2.txt: null for an empty line, otherwise { id, geonameid,
 * language, name, preferred, short, colloquial, historic, from, to } with numeric ids and
 * boolean flags ("1" is true). Fails on a line that does not have 10 columns or whose ids are
 * not numbers, naming the line.
 */
export function parseAlternateNameLine(line, lineNumber) {
    const text = line.replace(/\r$/, "");
    if (text === "")
        return null;
    const f = text.split("\t");
    if (f.length !== ALTERNATE_COLUMNS)
        throw new Error(`alternate names line ${lineNumber}: ${f.length} columns, expected ${ALTERNATE_COLUMNS}`);
    const id = Number(f[0]), geonameid = Number(f[1]);
    if (!/^\d+$/.test(f[0]) || !/^\d+$/.test(f[1]) || !Number.isSafeInteger(id) || !Number.isSafeInteger(geonameid))
        throw new Error(`alternate names line ${lineNumber}: alternateNameId or geonameid is not a number`);
    return {
        id: id,
        geonameid: geonameid,
        language: f[2],
        name: f[3],
        preferred: f[4] === "1",
        short: f[5] === "1",
        colloquial: f[6] === "1",
        historic: f[7] === "1",
        from: f[8],
        to: f[9],
    };
}

// The base of a language code: lower case, the part before "-" ("de-CH" → "de").
function baseLanguage(code) {
    return code.split("-")[0].trim().toLowerCase();
}

/**
 * The languages of each country of a countryInfo.txt text: { [country code]: [base language
 * codes] }, each list in file order without duplicates or empty entries. Skips "#" comment
 * lines and blank lines; fails on a data line with fewer than 16 columns, naming the line.
 */
export function parseCountryLanguages(text) {
    const languages = {};
    const lines = text.split("\n");
    for (let i = 0; i < lines.length; i++) {
        const line = lines[i].replace(/\r$/, "");
        if (line.trim() === "" || line.startsWith("#"))
            continue;
        const f = line.split("\t");
        if (f.length < 16)
            throw new Error(`country info line ${i + 1}: ${f.length} columns, expected at least 16`);
        const codes = [];
        for (const entry of f[15].split(",")) {
            const base = baseLanguage(entry);
            if (base !== "" && !codes.includes(base))
                codes.push(base);
        }
        languages[f[0]] = codes;
    }
    return languages;
}

/** Whether a name has at least one letter and all its letters are in the Latin script. */
export function isLatinScript(name) {
    const letters = name.match(/\p{L}/gu);
    return letters !== null && letters.every((c) => /\p{Script=Latin}/u.test(c));
}

/**
 * The local alternate names of a dump row: of `alternates` (the alternate-name rows of the
 * row's geonameid), in ascending alternateNameId order, the names in a language of the row's
 * country (`languages[row.country]`, base codes; "de-CH" counts as "de"), not colloquial, not
 * historic, without an end ("to") date, without tab, CR or LF, in the Latin script, and whose
 * fold (citysearch.mjs fold) differs from those of the name, the ASCII name and every name
 * kept before. The names are returned unmodified.
 */
export function selectAlternateNames(row, alternates, languages) {
    const allowed = (languages && languages[row.country]) || [];
    if (allowed.length === 0 || !Array.isArray(alternates))
        return [];
    const seen = new Set([fold(row.name), fold(row.asciiName)]);
    const kept = [];
    for (const alternate of alternates.slice().sort((a, b) => a.id - b.id)) {
        if (!allowed.includes(baseLanguage(alternate.language)))
            continue;
        if (alternate.colloquial || alternate.historic || alternate.to !== "")
            continue;
        if (/[\t\r\n]/.test(alternate.name) || !isLatinScript(alternate.name))
            continue;
        const folded = fold(alternate.name);
        if (seen.has(folded))
            continue;
        seen.add(folded);
        kept.push(alternate.name);
    }
    return kept;
}

/** A coordinate rounded to 2 decimals, as a number (−0 becomes 0). */
export function round2(value) {
    const rounded = Number(value.toFixed(2));
    return rounded === 0 ? 0 : rounded;
}

function byPopulation(a, b) {
    return b.population - a.population || a.geonameid - b.geonameid;
}

/**
 * The city list: rows with population ≥ threshold, with only name, ASCII name (empty when
 * equal to the name), country code, latitude and longitude rounded to 2 decimals, population
 * and alternateNames; sorted by population descending, then geonameid ascending.
 * names (optional): { threshold, alternates: Map<geonameid, alternate-name rows>, languages }.
 * alternateNames is selectAlternateNames of the row for a population ≥ names.threshold, and
 * [] otherwise or without names.
 */
export function deriveCities(rows, threshold, names) {
    return rows
        .filter((row) => row.population >= threshold)
        .sort(byPopulation)
        .map((row) => ({
            name: row.name,
            asciiName: row.asciiName === row.name ? "" : row.asciiName,
            country: row.country,
            lat: round2(row.lat),
            lon: round2(row.lon),
            population: row.population,
            alternateNames: names && row.population >= names.threshold
                ? selectAlternateNames(row, names.alternates.get(row.geonameid) || [], names.languages)
                : [],
        }));
}

// Escapes text for a template literal: backslash, backtick and dollar sign (so no `${`
// substitution can start), and carriage returns.
function templateEscape(text) {
    return text.replace(/[\\`$]/g, (c) => "\\" + c).replace(/\r/g, "\\r");
}

/**
 * One line of the shipped city encoding, tab-separated: name, ASCII name, country, lat, lon,
 * population, then one column per alternate name (none for a city without alternate names).
 */
export function encodeCityLine(city) {
    return [city.name, city.asciiName, city.country, String(city.lat), String(city.lon), String(city.population)]
        .concat(city.alternateNames || []).join("\t");
}

function header(title, meta, lines) {
    return [
        "// SPDX-License-Identifier: CC-BY-4.0",
        `// ${title}`,
        "// Generated by tools/build-places.mjs from the GeoNames dump; do not edit (docs/place.md).",
        `// Source: ${meta.url}`,
        `// Dump file: ${meta.dump}, SHA-256 ${meta.sha256}`,
        ...lines,
        `// ${CREDIT}`,
        "",
    ].join("\n");
}

/**
 * The city list as an ES module: a header comment, `SOURCE` (url, dump, sha256, threshold,
 * count, license, credit, and with meta.alternates also alternates: { url, dump, sha256,
 * languagesUrl, languagesSha256, threshold, cities, names }, where cities counts the cities
 * with at least one alternate name and names all alternate names) and `CITIES`, one template
 * literal with one city per line (encodeCityLine), in list order.
 * meta: { url, dump, sha256, threshold, alternates? }, meta.alternates: { url, dump, sha256,
 * languagesUrl, languagesSha256, threshold }.
 */
export function encodeCitiesModule(cities, meta) {
    const source = {
        url: meta.url,
        dump: meta.dump,
        sha256: meta.sha256,
        threshold: meta.threshold,
        count: cities.length,
    };
    const lines = [
        `// Cities with a population of at least ${meta.threshold}: ${cities.length}. Columns: name, ASCII name (empty`,
        "// when equal to the name), country code, latitude, longitude (2 decimals), population.",
    ];
    if (meta.alternates) {
        const a = meta.alternates;
        const named = cities.filter((c) => (c.alternateNames || []).length > 0).length;
        const total = cities.reduce((sum, c) => sum + (c.alternateNames || []).length, 0);
        source.alternates = {
            url: a.url,
            dump: a.dump,
            sha256: a.sha256,
            languagesUrl: a.languagesUrl,
            languagesSha256: a.languagesSha256,
            threshold: a.threshold,
            cities: named,
            names: total,
        };
        lines.push(
            `// Alternate names: ${a.url}, file ${a.dump}, SHA-256 ${a.sha256}`,
            `// Country languages: ${a.languagesUrl}, SHA-256 ${a.languagesSha256}`,
            `// Further columns, for cities with a population of at least ${a.threshold} (${named} cities, ${total}`,
            "// names): their alternate names in a language of their country, Latin script, not colloquial,",
            "// historic or ended, distinct after folding from the name, the ASCII name and each other.",
        );
    }
    source.license = LICENSE;
    source.credit = CREDIT;
    return header("World cities for the place search of the settings page (citysearch.mjs parseCities).", meta, lines)
        + `export const SOURCE = Object.freeze(${JSON.stringify(source)});\n`
        + "export const CITIES = `" + cities.map((c) => templateEscape(encodeCityLine(c))).join("\n") + "`;\n";
}

function bestPerKey(rows, keyOf) {
    const best = new Map();
    for (const row of rows) {
        const key = keyOf(row);
        if (!key)
            continue;
        const current = best.get(key);
        if (!current || byPopulation(row, current) < 0)
            best.set(key, row);
    }
    const table = {};
    for (const key of [...best.keys()].sort()) {
        const row = best.get(key);
        table[key] = [row.name, row.country, round2(row.lat), round2(row.lon)];
    }
    return table;
}

/**
 * The default-place table: TIME_ZONES maps each IANA time zone of the rows to its most
 * populous city, REGIONS each country code to its most populous city (ties: the lowest
 * geonameid); entries [name, country, lat, lon], keys sorted.
 */
export function deriveDefaultPlaces(rows) {
    return {
        TIME_ZONES: bestPerKey(rows, (row) => row.timeZone),
        REGIONS: bestPerKey(rows, (row) => row.country),
    };
}

function encodeTable(name, table) {
    const lines = Object.keys(table).map((key) => `    ${JSON.stringify(key)}: Object.freeze(${JSON.stringify(table[key])}),`);
    return `export const ${name} = Object.freeze({\n${lines.join("\n")}\n});\n`;
}

/** The default-place table as an ES module: header, SOURCE, TIME_ZONES and REGIONS. */
export function encodeDefaultPlacesModule(tables, meta) {
    const source = {
        url: meta.url,
        dump: meta.dump,
        sha256: meta.sha256,
        timeZones: Object.keys(tables.TIME_ZONES).length,
        regions: Object.keys(tables.REGIONS).length,
        license: LICENSE,
        credit: CREDIT,
    };
    return header("Default places: the most populous city per time zone and per country (place.mjs defaultPlace).", meta, [
        `// Derived from all rows of the dump: ${source.timeZones} time zones, ${source.regions} countries.`,
        "// Entries: [name, country code, latitude, longitude (2 decimals)].",
    ])
        + `export const SOURCE = Object.freeze(${JSON.stringify(source)});\n`
        + encodeTable("TIME_ZONES", tables.TIME_ZONES)
        + encodeTable("REGIONS", tables.REGIONS);
}

/**
 * Encoded size in bytes (UTF-8) of the city module for a threshold, with the alternate names
 * of `names` (optional, as for deriveCities; meta.alternates.threshold is set to
 * names.threshold): { threshold, count, namedCities, names, bytes }.
 */
export function sizeForThreshold(rows, threshold, meta, names) {
    const cities = deriveCities(rows, threshold, names);
    const m = Object.assign({}, meta, { threshold });
    if (names && meta.alternates)
        m.alternates = Object.assign({}, meta.alternates, { threshold: names.threshold });
    return {
        threshold,
        count: cities.length,
        namedCities: cities.filter((c) => c.alternateNames.length > 0).length,
        names: cities.reduce((sum, c) => sum + c.alternateNames.length, 0),
        bytes: Buffer.byteLength(encodeCitiesModule(cities, m), "utf8"),
    };
}
