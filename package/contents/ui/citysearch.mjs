// SPDX-License-Identifier: MIT
//
// City search for the place settings: parsing the bundled city list, a folded index over each
// city's name, ASCII name and local alternate names, and a ranked, bounded search that ignores
// case and diacritics. Every function is pure: no clock
// reads, no state. The module does not import the city list: the settings page imports
// ../data/cities.mjs and passes CITIES in, so the wallpaper never loads the list.
// See docs/place.md.
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "citysearch.mjs" as CitySearch`. Self-contained: no imports, no top-level await,
// no `import.meta`.

/** Default and largest number of results. */
export const DEFAULT_LIMIT = 20;
export const MAX_LIMIT = 100;
/** Longest query considered, characters; the rest is ignored. */
export const MAX_QUERY_LENGTH = 64;

/**
 * The cities of the shipped encoding (package/contents/data/cities.mjs CITIES: one city per
 * line, tab-separated name, ASCII name (empty when equal to the name), country code,
 * latitude, longitude, population, then zero or more alternate names) in file order, which
 * is population descending: [{ name, asciiName, country, lat, lon, population,
 * alternateNames }]. Lines with fewer than six fields are skipped; empty alternate fields are
 * dropped.
 */
export function parseCities(text) {
    const cities = [];
    const lines = typeof text === "string" ? text.split("\n") : [];
    for (const line of lines) {
        if (line === "")
            continue;
        const f = line.split("\t");
        if (f.length < 6)
            continue;
        cities.push({
            name: f[0],
            asciiName: f[1] === "" ? f[0] : f[1],
            country: f[2],
            lat: Number(f[3]),
            lon: Number(f[4]),
            population: Number(f[5]),
            alternateNames: f.slice(6).filter((s) => s !== ""),
        });
    }
    return cities;
}

// Letters that canonical decomposition leaves whole, and their base letters.
const LETTERS = Object.freeze({
    "ł": "l", "ø": "o", "đ": "d", "ð": "d", "ħ": "h", "ı": "i", "ß": "ss", "æ": "ae", "œ": "oe", "þ": "th",
    "ŀ": "l", "ŧ": "t", "ƒ": "f", "ĸ": "k",
});
const LETTER_PATTERN = new RegExp("[" + Object.keys(LETTERS).join("") + "]", "g");
// Combining marks: the Combining Diacritical Marks blocks (base, extended, supplement, for
// symbols) and the combining half marks.
const MARKS = /[\u0300-\u036f\u1ab0-\u1aff\u1dc0-\u1dff\u20d0-\u20ff\ufe20-\ufe2f]/g;

/**
 * The search form of a text: lower case, canonically decomposed with the combining marks
 * removed, the letters of LETTERS replaced by their base letters, trimmed, inner whitespace
 * collapsed to one space. Non-strings fold to "".
 */
export function fold(text) {
    if (typeof text !== "string")
        return "";
    return text.toLowerCase()
        .normalize("NFD")
        .replace(MARKS, "")
        .replace(LETTER_PATTERN, (c) => LETTERS[c])
        .trim()
        .replace(/\s+/g, " ");
}

/**
 * The search index of a city list: { entries, text, starts }. entries holds { city, name,
 * ascii, alternates } per city in list order, with the folded name, the folded ASCII name
 * (null when it folds to the name) and the folded alternate names (without those that fold to
 * the name, the ASCII name or an earlier alternate); text joins them, one city per line
 * ("\n"), the ASCII name and each alternate after a tab; starts[i] is where city i's line
 * starts in text. A query is then found with the engine's native string search over text,
 * whose order is the list order; a folded query holds no tab or newline, so a match never
 * spans two fields.
 */
export function buildIndex(cities) {
    const entries = [], starts = [], parts = [];
    let offset = 0;
    for (const city of Array.isArray(cities) ? cities : []) {
        const name = fold(city.name);
        const ascii = fold(city.asciiName);
        const entry = { city: city, name: name, ascii: ascii === name ? null : ascii, alternates: [] };
        for (const alternate of Array.isArray(city.alternateNames) ? city.alternateNames : []) {
            const folded = fold(alternate);
            if (folded !== "" && folded !== name && folded !== entry.ascii && entry.alternates.indexOf(folded) < 0)
                entry.alternates.push(folded);
        }
        const fields = entry.ascii === null ? [name] : [name, entry.ascii];
        const line = fields.concat(entry.alternates).join("\t");
        entries.push(entry);
        starts.push(offset);
        parts.push(line);
        offset += line.length + 1;
    }
    return { entries: entries, text: parts.join("\n"), starts: starts };
}

function compareEntries(a, b) {
    if (a.city.population !== b.city.population)
        return b.city.population - a.city.population;
    if (a.name !== b.name)
        return a.name < b.name ? -1 : 1;
    if (a.city.country !== b.city.country)
        return a.city.country < b.city.country ? -1 : 1;
    return 0;
}

function clampLimit(limit) {
    if (limit === undefined || limit === null || typeof limit !== "number" || Number.isNaN(limit))
        return DEFAULT_LIMIT;
    return Math.min(MAX_LIMIT, Math.max(1, Math.floor(limit)));
}

// The index of the line that holds text position pos (binary search over starts).
function lineAt(starts, pos) {
    let lo = 0, hi = starts.length - 1;
    while (lo < hi) {
        const mid = (lo + hi + 1) >> 1;
        if (starts[mid] <= pos)
            lo = mid;
        else
            hi = mid - 1;
    }
    return lo;
}

/**
 * At most `limit` cities (clamped to [1, MAX_LIMIT]; default DEFAULT_LIMIT) whose folded name,
 * ASCII name or one of whose alternate names contains the folded query (its first
 * MAX_QUERY_LENGTH characters), each city once: first those where one of them starts with the
 * query, then the others; within each group by population
 * descending, then folded name, then country. An empty query finds nothing. The index comes
 * from buildIndex of a list in population-descending order (parseCities keeps the file order),
 * so the matches arrive in that order and the search stops once no later city can rank. The
 * results are the city objects given to buildIndex, so a city found by an alternate name still
 * carries its main name.
 */
export function searchCities(index, query, limit) {
    const max = clampLimit(limit);
    const q = fold(typeof query === "string" ? query.slice(0, MAX_QUERY_LENGTH) : "");
    if (q === "" || !index || !Array.isArray(index.entries) || typeof index.text !== "string")
        return [];
    const entries = index.entries, starts = index.starts, text = index.text;
    const prefix = [], substring = [];
    let pos = text.indexOf(q);
    while (pos >= 0) {
        const line = lineAt(starts, pos);
        const entry = entries[line];
        const population = entry.city.population;
        // Enough prefix matches, and no later city can tie with the last of them.
        if (prefix.length >= max && population < prefix[max - 1].city.population)
            break;
        if (entry.name.startsWith(q) || (entry.ascii !== null && entry.ascii.startsWith(q))
                || entry.alternates.some((alternate) => alternate.startsWith(q))) {
            prefix.push(entry);
        } else if (prefix.length < max && (substring.length < max || population === substring[substring.length - 1].city.population)) {
            substring.push(entry);
        }
        // Continue on the next line: one result per city.
        if (line + 1 >= starts.length)
            break;
        pos = text.indexOf(q, starts[line + 1]);
    }
    prefix.sort(compareEntries);
    substring.sort(compareEntries);
    return prefix.concat(substring).slice(0, max).map((entry) => entry.city);
}
