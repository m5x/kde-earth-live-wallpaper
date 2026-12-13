// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/place.mjs with the shipped default-place table
// (package/contents/data/default-places.mjs): the time-zone lookup, the region as second
// choice, the Prague Castle fallback, malformed inputs, the territory of locale names, the
// table's entries and the quick places.
import { test } from "node:test";
import assert from "node:assert/strict";

import * as place from "../../package/contents/ui/place.mjs";
import * as table from "../../package/contents/data/default-places.mjs";

test("a known time zone gives its most populous city", () => {
    const prague = place.defaultPlace({ timeZone: "Europe/Prague", territory: "" }, table);
    assert.equal(prague.source, "timezone");
    assert.equal(prague.country, "CZ");
    assert.ok(Math.abs(prague.lat - 50.09) <= 0.2 && Math.abs(prague.lon - 14.42) <= 0.2, JSON.stringify(prague));
    const newYork = place.defaultPlace({ timeZone: "America/New_York", territory: "DE" }, table);
    assert.equal(newYork.source, "timezone", "the time zone wins over the region");
    assert.equal(newYork.name, "New York City");
    assert.equal(newYork.country, "US");
});

test("an unknown time zone falls back to the region, then to Prague Castle", () => {
    const region = place.defaultPlace({ timeZone: "Mars/Olympus_Mons", territory: "CZ" }, table);
    assert.equal(region.source, "region");
    assert.deepEqual([region.name, region.country, region.lat, region.lon], table.REGIONS.CZ);
    assert.equal(place.defaultPlace({ timeZone: "", territory: "cz" }, table).source, "region", "lower-case codes are normalized");
    const fallback = place.defaultPlace({ timeZone: "Etc/UTC", territory: "" }, table);
    assert.deepEqual(fallback, { source: "fallback", name: "Prague Castle", country: "CZ", lat: 50.09, lon: 14.40 });
    for (const zone of ["UTC", "Etc/UTC", "GMT", "Etc/GMT+5"])
        assert.equal(place.defaultPlace({ timeZone: zone }, table).source, "fallback", zone);
});

test("malformed inputs never throw and fall through", () => {
    const inputs = [undefined, null, 42, "x", [], {}, { timeZone: 7, territory: {} }, { timeZone: null, territory: "CZE" },
        { timeZone: "__proto__", territory: "__" }, { timeZone: "constructor", territory: "toString" }];
    for (const readings of inputs) {
        for (const t of [table, undefined, null, {}, { TIME_ZONES: 5, REGIONS: "x" }]) {
            const result = place.defaultPlace(readings, t);
            assert.equal(result.source, "fallback", JSON.stringify(readings));
        }
    }
    const broken = { TIME_ZONES: { "Europe/Prague": ["Prague", "CZ", NaN, 14] }, REGIONS: { CZ: ["", "CZ", 50, 14] } };
    assert.equal(place.defaultPlace({ timeZone: "Europe/Prague", territory: "CZ" }, broken).source, "fallback");
});

test("territoryOfLocaleName", () => {
    const cases = {
        cs_CZ: "CZ", de_AT: "AT", "de_DE.UTF-8": "DE", "de_DE@euro": "DE", sr_Latn_RS: "RS", "sr_RS.UTF-8@latin": "RS",
        "en-GB": "GB", cs_cz: "CZ", C: null, POSIX: null, en: null, "C.UTF-8": null, es_419: null, "": null,
    };
    for (const [name, expected] of Object.entries(cases))
        assert.equal(place.territoryOfLocaleName(name), expected, name);
    for (const value of [undefined, null, 5, {}])
        assert.equal(place.territoryOfLocaleName(value), null);
});

test("every table entry has a name and coordinates in range", () => {
    for (const t of [table.TIME_ZONES, table.REGIONS]) {
        assert.ok(Object.keys(t).length > 100);
        for (const [key, entry] of Object.entries(t)) {
            assert.ok(typeof entry[0] === "string" && entry[0].length > 0, key);
            assert.ok(Number.isFinite(entry[2]) && entry[2] >= -90 && entry[2] <= 90, key);
            assert.ok(Number.isFinite(entry[3]) && entry[3] >= -180 && entry[3] <= 180, key);
        }
    }
});

test("the quick places: upstream's entries and the mirrored South Pole", () => {
    assert.deepEqual(place.QUICK_PLACES.map((p) => [p.id, p.name, p.lat, p.lon]), [
        ["europe", "Europe", 48, 12],
        ["northAmerica", "North America", 40, -98],
        ["southAmerica", "South America", -15, -60],
        ["africa", "Africa", 5, 20],
        ["asia", "Asia", 30, 95],
        ["australia", "Australia", -25, 134],
        ["northPole", "North Pole", 80, 0],
        ["southPole", "South Pole", -80, 0],
    ]);
    assert.deepEqual(place.FALLBACK_PLACE, { name: "Prague Castle", country: "CZ", lat: 50.09, lon: 14.40 });
});
