// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/infoline.mjs: the composition of the info line (with and
// without the place, with and without live clouds and the solar- and lunar-eclipse notices, the separator and
// texts from the translator; another body's line through the chain InfoLine.qml uses, with the
// night-side note near inferior conjunction and around new Moon as seen from the Earth), the
// distance's unit (km below 0.02 AU)
// and the coordinate format (one decimal, hemisphere from the value as shown, the locale's
// number format passed in).
import { test } from "node:test";
import assert from "node:assert/strict";

import { composeInfoLine, distanceParts, formatCoordinate, KM_BELOW_AU } from "../../package/contents/ui/infoline.mjs";
import { AU_KM, BODY_IDS, bodyState, earthSunDistanceAu } from "../../package/contents/ui/astronomy.mjs";
import { bodyStateForMotion, litFromEarth, seesNightSide } from "../../package/contents/ui/bodylook.mjs";
import { lunarEclipseInProgress } from "../../package/contents/ui/shadow.mjs";

// A stub translator: English texts, as the package ships them.
const EN = {
    separator: "  ·  ",
    sunOverhead: (lat, lon) => "Sun overhead at " + lat + ", " + lon,
    liveClouds: "Live clouds",
    solarEclipse: "Solar eclipse in progress",
    lunarEclipse: "Lunar eclipse in progress",
    distanceAu: (text) => text + " AU from the Earth",
    distanceKm: (text) => text + " km from the Earth",
    nightSide: (text) => "almost exactly between the Earth and the Sun – we see its night side (" + text + " % lit)",
    sunLiveImage: "Sun (live image: NASA SDO)",
};
// A stub with recognisable texts, to show that every text comes from the translator.
const MARKED = {
    separator: " | ",
    sunOverhead: (lat, lon) => "[sun " + lat + " " + lon + "]",
    liveClouds: "[live]",
    solarEclipse: "[eclipse]",
    lunarEclipse: "[lunar]",
    distanceAu: (text) => "[au " + text + "]",
    distanceKm: (text) => "[km " + text + "]",
    nightSide: (text) => "[night " + text + "]",
    sunLiveImage: "[sdo]",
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

test("the Earth: a missing or non-object body part gives the same line", () => {
    const all = Object.assign({}, PARTS, { liveClouds: true, solarEclipse: true });
    for (const parts of [PARTS, all, Object.assign({}, PARTS, { lunarEclipse: true })]) {
        const line = composeInfoLine(parts, EN);
        for (const body of [undefined, null, "mars", 1])
            assert.equal(composeInfoLine(Object.assign({}, parts, { body: body }), EN), line, String(body));
    }
});

const MARS = { id: "mars", name: "Mars", distanceText: "1.52", distanceUnit: "au" };

test("another body: name, date and time, Sun overhead on it, distance; no place, live clouds or solar eclipse", () => {
    const body = Object.assign({}, PARTS, { liveClouds: true, solarEclipse: true, lunarEclipse: true, body: MARS });
    assert.equal(composeInfoLine(body, EN),
        "Mars  ·  20 03 2026 14:05  ·  Sun overhead at 0.1° S, 32.6° W  ·  1.52 AU from the Earth");
    assert.equal(composeInfoLine(body, MARKED), "Mars | 20 03 2026 14:05 | [sun 0.1° S 32.6° W] | [au 1.52]");
    const km = Object.assign({}, body, { body: { id: "mars", name: "Mars", distanceText: "384,400", distanceUnit: "km" } });
    assert.equal(composeInfoLine(km, MARKED), "Mars | 20 03 2026 14:05 | [sun 0.1° S 32.6° W] | [km 384,400]");
});

test("another body: the lunar-eclipse notice is kept for the Moon and omitted for Mars", () => {
    const moonBody = { id: "moon", name: "Moon", distanceText: "384,400", distanceUnit: "km" };
    const moon = Object.assign({}, PARTS, { body: moonBody, lunarEclipse: true });
    assert.equal(composeInfoLine(moon, EN),
        "Moon  ·  20 03 2026 14:05  ·  Sun overhead at 0.1° S, 32.6° W  ·  384,400 km from the Earth  ·  Lunar eclipse in progress");
    assert.equal(composeInfoLine(moon, MARKED), "Moon | 20 03 2026 14:05 | [sun 0.1° S 32.6° W] | [km 384,400] | [lunar]");
    assert.equal(composeInfoLine(Object.assign({}, moon, { lunarEclipse: false }), EN),
        "Moon  ·  20 03 2026 14:05  ·  Sun overhead at 0.1° S, 32.6° W  ·  384,400 km from the Earth");
    assert.equal(composeInfoLine(Object.assign({}, moon, { body: MARS }), EN),
        "Mars  ·  20 03 2026 14:05  ·  Sun overhead at 0.1° S, 32.6° W  ·  1.52 AU from the Earth");
});

test("distanceParts: km below 0.02 AU (rounded), AU from 0.02 on", () => {
    assert.deepEqual(distanceParts(0.0026, AU_KM), { unit: "km", value: Math.round(0.0026 * AU_KM) });
    assert.deepEqual(distanceParts(0.0026, AU_KM), { unit: "km", value: 388954 });
    assert.deepEqual(distanceParts(4.95, AU_KM), { unit: "au", value: 4.95 });
    assert.deepEqual(distanceParts(0.02, AU_KM), { unit: "au", value: 0.02 });
    assert.equal(distanceParts(0.0199999, AU_KM).unit, "km");
    assert.equal(KM_BELOW_AU, 0.02);
    for (const bad of [NaN, Infinity, -1, "1", null])
        assert.throws(() => distanceParts(bad, AU_KM), TypeError, String(bad));
    for (const bad of [0, -1, NaN, "1"])
        assert.throws(() => distanceParts(1, bad), TypeError, String(bad));
});

// The chain InfoLine.qml uses for another body: bodyStateForMotion (with the light-time in
// "fromEarth") → formatCoordinate → distanceParts, litFromEarth → seesNightSide → composeInfoLine,
// with the C locale's numbers.
const NAMES = { moon: "Moon", mercury: "Mercury", venus: "Venus", mars: "Mars", jupiter: "Jupiter", saturn: "Saturn",
    uranus: "Uranus", neptune: "Neptune" };
const C_GROUPED = (value, decimals) => value.toLocaleString("en-US", { minimumFractionDigits: decimals,
    maximumFractionDigits: decimals });

function lineThroughTheChain(body, motion, timeMs) {
    const state = bodyStateForMotion(body, motion, timeMs);
    const distance = distanceParts(state.earthDistance, AU_KM);
    const lit = litFromEarth(body, motion, state);
    return composeInfoLine({
        body: { id: body, name: NAMES[body], distanceUnit: distance.unit,
            distanceText: C_GROUPED(distance.value, distance.unit === "km" ? 0 : 2),
            nightSideLitText: seesNightSide(lit) ? C_GROUPED(lit * 100, 1) : "" },
        dateTimeText: "15 01 2026 12:00",
        sunLatText: formatCoordinate(state.sun.lat, N, S, C_NUMBER),
        sunLonText: formatCoordinate(state.sun.lon, E, W, C_NUMBER),
        lunarEclipse: lunarEclipseInProgress(timeMs)
    }, EN);
}

// Independent of the chain: the expected text from bodyState itself.
function hemisphere(value, positive, negative) {
    const r = Math.round(value * 10) / 10;
    return Math.abs(r).toFixed(1) + "° " + (r >= 0 ? positive : negative);
}

test("the info line's contents per body, in fixed and in fromEarth (light-time only there)", () => {
    const t = Date.UTC(2026, 0, 15, 12, 0);
    for (const body of BODY_IDS) {
        for (const motion of ["fixed", "fromEarth"]) {
            const state = bodyState(body, t, { lightTime: motion === "fromEarth" });
            const km = state.earthDistance < 0.02;
            const distance = km
                ? Math.round(state.earthDistance * AU_KM).toLocaleString("en-US") + " km from the Earth"
                : state.earthDistance.toFixed(2) + " AU from the Earth";
            const expected = NAMES[body] + "  ·  15 01 2026 12:00  ·  Sun overhead at "
                + hemisphere(state.sun.lat, "N", "S") + ", " + hemisphere(state.sun.lon, "E", "W") + "  ·  " + distance;
            assert.equal(lineThroughTheChain(body, motion, t), expected, body + " " + motion);
            assert.equal(km, body === "moon", body + ": km only for the Moon");
        }
    }
});

// The Earth–Sun distance, independently of astronomy.mjs: the Astronomical Almanac's low-precision
// formula R = 1.00014 − 0.01671 cos g − 0.00014 cos 2g (AU), g = 357.529° + 0.98560028° · d.
function almanacSunDistanceAu(timeMs) {
    const d = timeMs / 86400000 + 2440587.5 - 2451545.0;
    const g = (357.529 + 0.98560028 * d) * Math.PI / 180;
    return 1.00014 - 0.01671 * Math.cos(g) - 0.00014 * Math.cos(2 * g);
}

// The chain InfoLine.qml uses for the Sun: earthSunDistanceAu → distanceParts → composeInfoLine.
function sunLineThroughTheChain(timeMs, tr) {
    const distance = distanceParts(earthSunDistanceAu(timeMs), AU_KM);
    return composeInfoLine({
        body: { id: "sun", name: "Sun", distanceUnit: distance.unit, distanceText: C_GROUPED(distance.value, 2) },
        dateTimeText: "DATE TIME",
        sunLatText: "LAT",
        sunLonText: "LON",
        placeName: "Prague",
        liveClouds: true,
        solarEclipse: true,
        lunarEclipse: true,
    }, tr || EN);
}

test("the Sun: its name, the date and time and its distance from the Earth, nothing else", () => {
    // Near the 2026 perihelion (3 January) and aphelion (6 July).
    const perihelion = Date.UTC(2026, 0, 3, 17, 0), aphelion = Date.UTC(2026, 6, 6, 12, 0);
    assert.equal(almanacSunDistanceAu(perihelion).toFixed(2), "0.98");
    assert.equal(almanacSunDistanceAu(aphelion).toFixed(2), "1.02");
    assert.equal(sunLineThroughTheChain(perihelion), "Sun  ·  DATE TIME  ·  0.98 AU from the Earth");
    assert.equal(sunLineThroughTheChain(aphelion), "Sun  ·  DATE TIME  ·  1.02 AU from the Earth");
    for (const t of [perihelion, aphelion])
        assert.ok(Math.abs(earthSunDistanceAu(t) - almanacSunDistanceAu(t)) < 0.0005, new Date(t).toISOString());
    // Every text comes from the translator; the place, the sub-solar point, the live-clouds note and
    // both eclipse notices are omitted whatever the parts say.
    const marked = sunLineThroughTheChain(perihelion, MARKED);
    assert.equal(marked, "Sun | DATE TIME | [au 0.98]");
    for (const absent of ["Prague", "LAT", "LON", "[sun", "[live]", "[eclipse]", "[lunar]"])
        assert.ok(!marked.includes(absent), absent);
});

test("the Sun with NASA's live image shown: the live-image name, from the translator; the flag changes nothing else", () => {
    const sun = { body: { id: "sun", name: "Sun", distanceUnit: "au", distanceText: "0.98" }, dateTimeText: "DATE TIME" };
    assert.equal(composeInfoLine(sun, EN), "Sun  ·  DATE TIME  ·  0.98 AU from the Earth");
    assert.equal(composeInfoLine(Object.assign({ sunLiveImage: true }, sun), EN),
        "Sun (live image: NASA SDO)  ·  DATE TIME  ·  0.98 AU from the Earth");
    assert.equal(composeInfoLine(Object.assign({ sunLiveImage: true }, sun), MARKED), "[sdo] | DATE TIME | [au 0.98]");
    for (const value of [false, "true", 1, null, undefined])
        assert.equal(composeInfoLine(Object.assign({ sunLiveImage: value }, sun), EN), "Sun  ·  DATE TIME  ·  0.98 AU from the Earth",
            String(value));
    // Ignored for every other body and the Earth.
    const mars = { body: { id: "mars", name: "Mars", distanceUnit: "au", distanceText: "1.52" }, dateTimeText: "20 03 2026 14:05",
        sunLatText: "0.1° S", sunLonText: "32.6° W" };
    assert.equal(composeInfoLine(Object.assign({ sunLiveImage: true }, mars), EN), composeInfoLine(mars, EN));
    assert.equal(composeInfoLine(Object.assign({ sunLiveImage: true }, PARTS), EN), composeInfoLine(PARTS, EN));
});

test("the Moon at a lunar-eclipse instant has the notice and Mars at that instant does not", () => {
    // The total lunar eclipse of 2026-03-03 (greatest eclipse about 11:33 UTC).
    const t = Date.UTC(2026, 2, 3, 11, 33);
    assert.equal(lunarEclipseInProgress(t), true);
    assert.ok(lineThroughTheChain("moon", "fixed", t).endsWith("  ·  Lunar eclipse in progress"));
    assert.ok(!lineThroughTheChain("mars", "fixed", t).includes("Lunar eclipse"));
});

const NIGHT_NOTE = "  ·  almost exactly between the Earth and the Sun – we see its night side (";

test("Venus at inferior conjunction as seen from the Earth: the night-side note after the distance", () => {
    const t = Date.UTC(2026, 9, 24, 14, 0);
    const line = lineThroughTheChain("venus", "fromEarth", t);
    assert.ok(line.endsWith(" AU from the Earth" + NIGHT_NOTE + "0.6 % lit)"), line);
    assert.ok(!lineThroughTheChain("venus", "fixed", t).includes("night side"), "no note in another motion");
    for (const motion of ["sun", "orbit"])
        assert.ok(!lineThroughTheChain("venus", motion, t).includes("night side"), motion);
});

test("the Moon around new Moon as seen from the Earth has the note too", () => {
    const line = lineThroughTheChain("moon", "fromEarth", Date.UTC(2026, 0, 18, 18, 0));
    assert.ok(line.endsWith(" km from the Earth" + NIGHT_NOTE + "0.1 % lit)"), line);
});

test("the night-side note: after the distance, before the lunar-eclipse notice, from the translator", () => {
    const venus = Object.assign({}, PARTS, { body: { id: "venus", name: "Venus", distanceText: "0.27", distanceUnit: "au",
        nightSideLitText: "0.6" } });
    assert.equal(composeInfoLine(venus, MARKED), "Venus | 20 03 2026 14:05 | [sun 0.1° S 32.6° W] | [au 0.27] | [night 0.6]");
    const moon = Object.assign({}, PARTS, { lunarEclipse: true, body: { id: "moon", name: "Moon", distanceText: "384,400",
        distanceUnit: "km", nightSideLitText: "3.1" } });
    assert.equal(composeInfoLine(moon, MARKED), "Moon | 20 03 2026 14:05 | [sun 0.1° S 32.6° W] | [km 384,400] | [night 3.1] | [lunar]");
    for (const value of ["", undefined, null, 0.6])
        assert.equal(composeInfoLine(Object.assign({}, venus, { body: Object.assign({}, venus.body, { nightSideLitText: value }) }), MARKED),
            "Venus | 20 03 2026 14:05 | [sun 0.1° S 32.6° W] | [au 0.27]", String(value));
    // The Sun ignores it.
    const sun = { body: { id: "sun", name: "Sun", distanceUnit: "au", distanceText: "0.98", nightSideLitText: "0.6" },
        dateTimeText: "DATE TIME" };
    assert.equal(composeInfoLine(sun, MARKED), "Sun | DATE TIME | [au 0.98]");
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
