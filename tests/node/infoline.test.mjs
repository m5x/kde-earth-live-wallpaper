// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/infoline.mjs: the composition of the info line (with and
// without the place, with and without live clouds and the solar- and lunar-eclipse notices, the separator and
// texts from the translator)
// and the coordinate format (one decimal, hemisphere from the value as shown, the locale's
// number format passed in).
import { test } from "node:test";
import assert from "node:assert/strict";

import { composeInfoLine, formatCoordinate } from "../../package/contents/ui/infoline.mjs";

// A stub translator: English texts, as the package ships them.
const EN = {
    separator: "  ·  ",
    sunOverhead: (lat, lon) => "Sun overhead at " + lat + ", " + lon,
    liveClouds: "Live clouds",
    solarEclipse: "Solar eclipse in progress",
    lunarEclipse: "Lunar eclipse in progress",
};
// A stub with recognisable texts, to show that every text comes from the translator.
const MARKED = {
    separator: " | ",
    sunOverhead: (lat, lon) => "[sun " + lat + " " + lon + "]",
    liveClouds: "[live]",
    solarEclipse: "[eclipse]",
    lunarEclipse: "[lunar]",
};

const C_NUMBER = (value, decimals) => value.toFixed(decimals);
const DE_NUMBER = (value, decimals) => value.toFixed(decimals).replace(".", ",");
const N = (t) => t + "° N", S = (t) => t + "° S", E = (t) => t + "° E", W = (t) => t + "° W";

const PARTS = { placeName: "Prague", dateTimeText: "20 03 2026 14:05", sunLatText: "0.1° S", sunLonText: "32.6° W" };

test("place, date and time, sun overhead; live clouds only while a live map is shown", () => {
    assert.equal(composeInfoLine(PARTS, EN), "Prague  ·  20 03 2026 14:05  ·  Sun overhead at 0.1° S, 32.6° W");
    assert.equal(composeInfoLine(Object.assign({}, PARTS, { liveClouds: true }), EN),
        "Prague  ·  20 03 2026 14:05  ·  Sun overhead at 0.1° S, 32.6° W  ·  Live clouds");
    assert.equal(composeInfoLine(Object.assign({}, PARTS, { liveClouds: "yes" }), EN),
        "Prague  ·  20 03 2026 14:05  ·  Sun overhead at 0.1° S, 32.6° W", "only true shows live clouds");
});

test("the solar-eclipse notice only while true, after the live-clouds note", () => {
    assert.equal(composeInfoLine(Object.assign({}, PARTS, { solarEclipse: true }), EN),
        "Prague  ·  20 03 2026 14:05  ·  Sun overhead at 0.1° S, 32.6° W  ·  Solar eclipse in progress");
    assert.equal(composeInfoLine(Object.assign({}, PARTS, { liveClouds: true, solarEclipse: true }), EN),
        "Prague  ·  20 03 2026 14:05  ·  Sun overhead at 0.1° S, 32.6° W  ·  Live clouds  ·  Solar eclipse in progress");
    for (const value of [false, "yes", 1, undefined])
        assert.equal(composeInfoLine(Object.assign({}, PARTS, { solarEclipse: value }), EN),
            "Prague  ·  20 03 2026 14:05  ·  Sun overhead at 0.1° S, 32.6° W", String(value));
});

test("the lunar-eclipse notice only while true, at the solar notice's place", () => {
    assert.equal(composeInfoLine(Object.assign({}, PARTS, { lunarEclipse: true }), EN),
        "Prague  ·  20 03 2026 14:05  ·  Sun overhead at 0.1° S, 32.6° W  ·  Lunar eclipse in progress");
    assert.equal(composeInfoLine(Object.assign({}, PARTS, { liveClouds: true, lunarEclipse: true }), EN),
        "Prague  ·  20 03 2026 14:05  ·  Sun overhead at 0.1° S, 32.6° W  ·  Live clouds  ·  Lunar eclipse in progress");
    for (const value of [false, "yes", 1, undefined, null])
        assert.equal(composeInfoLine(Object.assign({}, PARTS, { lunarEclipse: value }), EN),
            "Prague  ·  20 03 2026 14:05  ·  Sun overhead at 0.1° S, 32.6° W", String(value));
    assert.equal(composeInfoLine(Object.assign({}, PARTS, { lunarEclipse: true }), MARKED),
        "Prague | 20 03 2026 14:05 | [sun 0.1° S 32.6° W] | [lunar]", "the text comes from the translator");
});

test("an empty or missing place is omitted", () => {
    for (const placeName of ["", "   ", undefined, null, 42]) {
        assert.equal(composeInfoLine(Object.assign({}, PARTS, { placeName: placeName }), EN),
            "20 03 2026 14:05  ·  Sun overhead at 0.1° S, 32.6° W", String(placeName));
    }
    assert.equal(composeInfoLine(Object.assign({}, PARTS, { placeName: "  Łódź " }), EN).split("  ·  ")[0], "Łódź");
});

test("the separator and every text come from the translator", () => {
    assert.equal(composeInfoLine(Object.assign({}, PARTS, { liveClouds: true, solarEclipse: true }), MARKED),
        "Prague | 20 03 2026 14:05 | [sun 0.1° S 32.6° W] | [live] | [eclipse]");
});

test("the Earth: earthShown true or missing gives the same line", () => {
    const all = Object.assign({}, PARTS, { liveClouds: true, solarEclipse: true });
    for (const parts of [PARTS, all, Object.assign({}, PARTS, { lunarEclipse: true })]) {
        const line = composeInfoLine(parts, EN);
        assert.equal(composeInfoLine(Object.assign({}, parts, { earthShown: true }), EN), line);
        assert.equal(composeInfoLine(Object.assign({}, parts, { earthShown: "no" }), EN), line, "only false switches it");
    }
});

test("another body: the date and time only, no place, Sun overhead, live clouds or solar eclipse", () => {
    const body = Object.assign({}, PARTS, { liveClouds: true, solarEclipse: true, earthShown: false, shownBody: "mars" });
    assert.equal(composeInfoLine(body, EN), "20 03 2026 14:05");
    assert.equal(composeInfoLine(Object.assign({}, body, { shownBody: "jupiter" }), MARKED), "20 03 2026 14:05");
});

test("another body: the lunar-eclipse notice is kept for the Moon and omitted for Mars", () => {
    const moon = Object.assign({}, PARTS, { earthShown: false, shownBody: "moon", lunarEclipse: true });
    assert.equal(composeInfoLine(moon, EN), "20 03 2026 14:05  ·  Lunar eclipse in progress");
    assert.equal(composeInfoLine(moon, MARKED), "20 03 2026 14:05 | [lunar]");
    assert.equal(composeInfoLine(Object.assign({}, moon, { lunarEclipse: false }), EN), "20 03 2026 14:05");
    assert.equal(composeInfoLine(Object.assign({}, moon, { shownBody: "mars" }), EN), "20 03 2026 14:05");
});

test("coordinates: one decimal, hemisphere from the sign, the magnitude without a sign", () => {
    assert.equal(formatCoordinate(23.44, N, S, C_NUMBER), "23.4° N");
    assert.equal(formatCoordinate(-23.44, N, S, C_NUMBER), "23.4° S");
    assert.equal(formatCoordinate(179.96, E, W, C_NUMBER), "180.0° E");
    assert.equal(formatCoordinate(-32.61, E, W, C_NUMBER), "32.6° W");
    assert.equal(formatCoordinate(0, N, S, C_NUMBER), "0.0° N");
});

test("a value that rounds to zero takes the positive hemisphere: −0.04 reads 0.0° N, not 0.0° S", () => {
    assert.equal(formatCoordinate(-0.04, N, S, C_NUMBER), "0.0° N");
    assert.equal(formatCoordinate(-0.04, E, W, C_NUMBER), "0.0° E");
    assert.equal(formatCoordinate(0.04, N, S, C_NUMBER), "0.0° N");
    assert.equal(formatCoordinate(-0.06, N, S, C_NUMBER), "0.1° S");
});

test("the magnitude uses the number format passed in (decimal comma)", () => {
    assert.equal(formatCoordinate(-23.44, N, S, DE_NUMBER), "23,4° S");
    assert.equal(formatCoordinate(14.42, E, W, DE_NUMBER), "14,4° E");
    let received = null;
    formatCoordinate(-12.345, N, S, (value, decimals) => { received = [value, decimals]; return "x"; });
    assert.deepEqual(received, [12.3, 1], "the formatter gets the rounded magnitude and one decimal");
});
