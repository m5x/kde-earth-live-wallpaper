// SPDX-License-Identifier: MIT
//
// Places for Earth Live: the default place used while the user has not chosen one (from the
// system's time zone, else its region, else Prague Castle), the territory of a locale name,
// and the quick places of the settings page. Every function is pure: no clock reads, no state.
// The module does not import the default-place table: the caller (DefaultPlace.qml, tests)
// passes it in, so importing this module never loads the table. See docs/place.md.
//
// The quick places follow Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006): Place.quick in app/main.swift. Copyright (c)
// 2026 Henning Sobota, MIT License. The full licence text is in the repository's LICENSE file.
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "place.mjs" as Place`. Self-contained: no imports, no top-level await, no
// `import.meta`.

const freeze = Object.freeze;

/** The place when neither the time zone nor the region gives one (docs/decisions.md "Defaults"). */
export const FALLBACK_PLACE = freeze({ name: "Prague Castle", country: "CZ", lat: 50.09, lon: 14.40 });

/**
 * Quick places of the settings page: stable ids, English names (the settings page translates
 * them) and coordinates in degrees. All but the South Pole are upstream's Place.quick; the
 * South Pole mirrors upstream's North Pole.
 */
export const QUICK_PLACES = freeze([
    freeze({ id: "europe", name: "Europe", lat: 48, lon: 12 }),
    freeze({ id: "northAmerica", name: "North America", lat: 40, lon: -98 }),
    freeze({ id: "southAmerica", name: "South America", lat: -15, lon: -60 }),
    freeze({ id: "africa", name: "Africa", lat: 5, lon: 20 }),
    freeze({ id: "asia", name: "Asia", lat: 30, lon: 95 }),
    freeze({ id: "australia", name: "Australia", lat: -25, lon: 134 }),
    freeze({ id: "northPole", name: "North Pole", lat: 80, lon: 0 }),
    freeze({ id: "southPole", name: "South Pole", lat: -80, lon: 0 }),
]);

/**
 * The ISO 3166-1 alpha-2 territory (upper case) of a locale name such as QLocale::name()
 * returns ("cs_CZ", "sr_Latn_RS"; also "de_DE.UTF-8", "de_DE@euro", "en-GB"), or null when it
 * has none ("C", "POSIX", "en", "C.UTF-8", "es_419", non-strings).
 */
export function territoryOfLocaleName(name) {
    if (typeof name !== "string")
        return null;
    const base = name.split("@")[0].split(".")[0];
    const parts = base.split(/[_-]/);
    for (let i = parts.length - 1; i >= 1; i--) {
        if (/^[A-Za-z]{2}$/.test(parts[i]))
            return parts[i].toUpperCase();
    }
    return null;
}

function own(object, key) {
    return object !== null && typeof object === "object" && typeof key === "string"
        && Object.prototype.hasOwnProperty.call(object, key) ? object[key] : undefined;
}

function placeOf(entry, source) {
    if (!Array.isArray(entry) || entry.length < 4)
        return null;
    const name = entry[0], country = entry[1], lat = entry[2], lon = entry[3];
    if (typeof name !== "string" || name === "" || typeof lat !== "number" || typeof lon !== "number"
        || !Number.isFinite(lat) || !Number.isFinite(lon) || Math.abs(lat) > 90 || Math.abs(lon) > 180)
        return null;
    return { name: name, country: typeof country === "string" ? country : "", lat: lat, lon: lon, source: source };
}

/**
 * The default place { name, country, lat, lon, source }: the table's entry for the exact
 * IANA time-zone id (source "timezone"), else for the territory, an ISO 3166-1 alpha-2 code in
 * any case (source "region"), else FALLBACK_PLACE (source "fallback"). table is
 * { TIME_ZONES, REGIONS } as package/contents/data/default-places.mjs exports them. Malformed
 * or unknown inputs fall through; nothing throws.
 */
export function defaultPlace(readings, table) {
    const timeZone = own(readings, "timeZone");
    const territory = own(readings, "territory");
    const zones = own(table, "TIME_ZONES");
    const regions = own(table, "REGIONS");
    if (typeof timeZone === "string" && timeZone !== "") {
        const place = placeOf(own(zones, timeZone), "timezone");
        if (place)
            return place;
    }
    if (typeof territory === "string" && /^[A-Za-z]{2}$/.test(territory)) {
        const place = placeOf(own(regions, territory.toUpperCase()), "region");
        if (place)
            return place;
    }
    return Object.assign({ source: "fallback" }, FALLBACK_PLACE);
}
