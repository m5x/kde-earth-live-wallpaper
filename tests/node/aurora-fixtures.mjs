// SPDX-License-Identifier: MIT
// Synthetic OVATION files in NOAA's format for the tests of package/contents/ui/aurora.mjs. A pure
// ECMAScript module without Node built-ins, so that tests/qml/tst_aurora.qml imports it too.
//
// synthValue is Earth Now's synthOvation (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006, web/index.html), Copyright (c) 2026 Henning Sobota, MIT
// License: an oval around each geomagnetic pole at the colatitude (20 + 1.7 k)° with the width
// (1.8 + 0.22 k)° and the peak 100 · min(1, k / 5) %.
//
// NOAA's layout (as measured for the milestone's design): an object with "Observation Time",
// "Forecast Time", "Data Format" "[Longitude, Latitude, Aurora]", "coordinates" (one integer triple
// [lon, lat, %] per cell, longitude-major: [0, -90, …], [0, -89, …], …, [1, -90, …]) and "type"
// "MultiPoint", the triples joined by ", ".

const DEG = Math.PI / 180;
export const POLE_N = [80.8, -72.6];
export const POLE_S = [-80.8, 107.4];
export const OBSERVATION = "2026-12-22T01:28:00Z";
export const FORECAST = "2026-12-22T02:45:00Z";

function vec(lat, lon) {
    const la = lat * DEG, lo = lon * DEG;
    return [Math.cos(la) * Math.cos(lo), Math.sin(la), -Math.cos(la) * Math.sin(lo)];
}

function dot(a, b) {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

/**
 * Upstream's synthetic value (0 … 100, not rounded) of the cell lo (0 … 359), la (0 … 180 for
 * latitudes −90 … 90) for the Kp k, around the nearer geomagnetic pole, or around pole alone when
 * given ([lat, lon] in degrees).
 */
export function synthValue(k, lo, la, pole) {
    const q = vec(la - 90, lo);
    const near = pole ? dot(q, vec(pole[0], pole[1]))
        : Math.max(dot(q, vec(POLE_N[0], POLE_N[1])), dot(q, vec(POLE_S[0], POLE_S[1])));
    const c = Math.acos(Math.max(-1, Math.min(1, near)));
    const d = (c - (20 + 1.7 * k) * DEG) / ((1.8 + 0.22 * k) * DEG);
    return 100 * Math.min(1, k / 5) * Math.exp(-d * d * 1.8);
}

/**
 * A NOAA-shaped OVATION object. source is a Kp k (upstream's synthetic oval) or a function
 * (lo, la) → percentage; every value is rounded to an integer, as NOAA sends them.
 */
export function synthJson(source, observation, forecast) {
    const valueAt = typeof source === "function" ? source : function (lo, la) { return synthValue(source, lo, la); };
    const coordinates = [];
    for (let lo = 0; lo < 360; lo++)
        for (let la = 0; la <= 180; la++)
            coordinates.push([lo, la - 90, Math.round(valueAt(lo, la))]);
    return {
        "Observation Time": observation === undefined ? OBSERVATION : observation,
        "Forecast Time": forecast === undefined ? FORECAST : forecast,
        "Data Format": "[Longitude, Latitude, Aurora]",
        coordinates: coordinates,
        type: "MultiPoint"
    };
}

/** The object's text in NOAA's layout; a key whose value is undefined is left out. */
export function noaaText(json) {
    const parts = [];
    const keys = ["Observation Time", "Forecast Time", "Data Format"];
    for (let i = 0; i < keys.length; i++)
        if (json[keys[i]] !== undefined)
            parts.push(JSON.stringify(keys[i]) + ": " + JSON.stringify(json[keys[i]]));
    if (json.coordinates !== undefined) {
        if (Array.isArray(json.coordinates)) {
            const triples = [];
            for (let i = 0; i < json.coordinates.length; i++) {
                const c = json.coordinates[i];
                triples.push(Array.isArray(c) ? "[" + c.map(function (x) { return JSON.stringify(x); }).join(", ") + "]" : JSON.stringify(c));
            }
            parts.push("\"coordinates\": [" + triples.join(", ") + "]");
        } else {
            parts.push("\"coordinates\": " + JSON.stringify(json.coordinates));
        }
    }
    if (json.type !== undefined)
        parts.push("\"type\": " + JSON.stringify(json.type));
    return "{" + parts.join(", ") + "}";
}

function copy(json) {
    const out = Object.assign({}, json);
    out.coordinates = json.coordinates.slice();
    return out;
}

/** A copy of json without the triple at index. */
export function withoutTriple(json, index) {
    const out = copy(json);
    out.coordinates.splice(index, 1);
    return out;
}

/** A copy of json whose triple at index to repeats the cell of the triple at index from. */
export function withDuplicateTriple(json, from, to) {
    const out = copy(json);
    out.coordinates[to] = json.coordinates[from].slice();
    return out;
}

/** A copy of json with the triple at index from repeated at the end. */
export function withAppendedTriple(json, from) {
    const out = copy(json);
    out.coordinates.push(json.coordinates[from].slice());
    return out;
}

/** A copy of json whose triple at index is replaced by triple. */
export function withTriple(json, index, triple) {
    const out = copy(json);
    out.coordinates[index] = triple;
    return out;
}

/** The text cut to its first fraction (0 … 1), as from a broken transfer. */
export function truncated(text, fraction) {
    return text.slice(0, Math.floor(text.length * fraction));
}
