// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/citysearch.mjs on the shipped city list
// (package/contents/data/cities.mjs): case- and diacritics-insensitive matching on the name
// and the ASCII name, prefix matches before substring matches, larger cities first, the
// result bound, empty queries, deterministic ties, and the per-keystroke timing budget.
// The list carries GeoNames' main names, which for some cities are English exonyms (Prague,
// Munich, Vienna); native names are GeoNames alternate names and are not shipped.
import { test } from "node:test";
import assert from "node:assert/strict";

import { CITIES } from "../../package/contents/data/cities.mjs";
import * as cs from "../../package/contents/ui/citysearch.mjs";

const buildStart = performance.now();
const cities = cs.parseCities(CITIES);
const index = cs.buildIndex(cities);
const buildMs = performance.now() - buildStart;

function first(query) {
    const results = cs.searchCities(index, query);
    assert.ok(results.length > 0, `no result for ${JSON.stringify(query)}`);
    return results[0];
}

test("the shipped list parses in population order", () => {
    assert.ok(cities.length > 1000);
    for (let i = 1; i < cities.length; i++) assert.ok(cities[i - 1].population >= cities[i].population);
    for (const city of cities) assert.ok(city.asciiName !== "", "the ASCII name defaults to the name");
});

test("fold: lower case, no diacritics, special letters, collapsed whitespace", () => {
    assert.equal(cs.fold("Zürich"), "zurich");
    assert.equal(cs.fold("São Paulo"), "sao paulo");
    assert.equal(cs.fold("Łódź"), "lodz");
    assert.equal(cs.fold("Straße"), "strasse");
    assert.equal(cs.fold("Ørsted Æble Œuvre Þingvellir Đakovo Ħamrun"), "orsted aeble oeuvre thingvellir dakovo hamrun");
    assert.equal(cs.fold("İstanbul"), "istanbul");
    assert.equal(cs.fold("  New \t  York  "), "new york");
    assert.equal(cs.fold(42), "");
});

test("case and diacritics are ignored on the name and the ASCII name", () => {
    for (const q of ["prague", "Prague", "PRAGUE", "prag"]) assert.equal(first(q).name, "Prague", q);
    assert.equal(first("zurich").name, "Zürich");
    assert.equal(first("ZÜRICH").name, "Zürich");
    assert.equal(first("sao paulo").name, "São Paulo");
    for (const q of ["lodz", "Łódź", "LODZ"]) assert.equal(first(q).name, "Łódź", q);
    for (const q of ["köln", "koln", "koeln"]) assert.equal(first(q).name, "Köln", q);
    for (const q of ["düsseldorf", "dusseldorf", "duesseldorf"]) assert.equal(first(q).name, "Düsseldorf", q);
    assert.equal(first("reykjavik").name, "Reykjavík");
    assert.equal(first("usti nad").name, "Ústí nad Labem");
});

test("prefix matches come before substring matches; larger cities first within each", () => {
    const york = cs.searchCities(index, "york", 100);
    const firstSubstring = york.findIndex((c) => !cs.fold(c.name).startsWith("york") && !cs.fold(c.asciiName).startsWith("york"));
    assert.ok(firstSubstring > 0, "both groups present");
    const newYork = york.findIndex((c) => c.name === "New York City");
    assert.ok(newYork >= firstSubstring, "New York City is a substring match");
    assert.ok(york[0].population < york[newYork].population, "a smaller prefix match outranks a larger substring match");
    for (let i = 1; i < york.length; i++) {
        if (i !== firstSubstring) assert.ok(york[i - 1].population >= york[i].population, `order at ${i}`);
    }
});

test("the number of results is bounded", () => {
    assert.equal(cs.searchCities(index, "a").length, 20);
    assert.equal(cs.searchCities(index, "a", 0).length, 1);
    assert.equal(cs.searchCities(index, "a", -5).length, 1);
    assert.equal(cs.searchCities(index, "a", 1000).length, 100);
    assert.equal(cs.searchCities(index, "a", 7).length, 7);
    assert.equal(cs.searchCities(index, "a", NaN).length, 20);
    assert.deepEqual(cs.searchCities(index, "a", 3), cs.searchCities(index, "a", 20).slice(0, 3));
});

test("empty, whitespace and unmatched queries find nothing; long queries are cut", () => {
    for (const q of ["", "   ", "\t", undefined, null, 5]) assert.deepEqual(cs.searchCities(index, q), [], String(q));
    assert.deepEqual(cs.searchCities(index, "zzzzq"), []);
    assert.deepEqual(cs.searchCities(index, "a".repeat(65)), cs.searchCities(index, "a".repeat(64)));
    assert.deepEqual(cs.searchCities(null, "a"), []);
});

test("equal populations order by folded name, then country", () => {
    const synthetic = cs.buildIndex([
        { name: "Bravo", asciiName: "Bravo", country: "DE", lat: 0, lon: 0, population: 100 },
        { name: "Alpha", asciiName: "Alpha", country: "FR", lat: 0, lon: 0, population: 100 },
        { name: "Alpha", asciiName: "Alpha", country: "AT", lat: 0, lon: 0, population: 100 },
        { name: "Ålpha", asciiName: "Alpha", country: "SE", lat: 0, lon: 0, population: 50 },
        { name: "Xalpha", asciiName: "Xalpha", country: "CZ", lat: 0, lon: 0, population: 1000 },
    ]);
    assert.deepEqual(cs.searchCities(synthetic, "a").map((c) => c.name + c.country),
        ["AlphaAT", "AlphaFR", "ÅlphaSE", "XalphaCZ", "BravoDE"]);
    assert.deepEqual(cs.searchCities(synthetic, "alp", 2).map((c) => c.name + c.country), ["AlphaAT", "AlphaFR"]);
});

test("timing: every query of the fixed set is within one 60 Hz frame (16 ms)", () => {
    const queries = ["a", "s", "e", "é", "pra", "new y", "zzzzq"];
    const runs = 20;
    const times = {};
    for (const q of queries) {
        cs.searchCities(index, q);
        const start = performance.now();
        for (let i = 0; i < runs; i++) cs.searchCities(index, q);
        times[q] = (performance.now() - start) / runs;
    }
    console.log(`citysearch: ${cities.length} cities, parseCities + buildIndex ${buildMs.toFixed(1)} ms; per query (mean of ${runs}): `
        + queries.map((q) => `${JSON.stringify(q)} ${times[q].toFixed(3)} ms`).join(", "));
    for (const q of queries) assert.ok(times[q] <= 16, `${JSON.stringify(q)} took ${times[q].toFixed(2)} ms`);
});
