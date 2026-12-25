// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/sgp4.mjs, the orbit propagation and the reader of CelesTrak's CSV
// answer:
// - the published SGP4 verification cases of the near-Earth satellites;
// - NASA's own trajectory of the station against the element set of its start;
// - an instant as Unix ms or Date gives the state of its minutes after the epoch;
// - the CSV line is read exactly, and everything that is not the station's orbit is refused;
// - an element set is checked field by field, whatever it was made from;
// - orbits outside the model are refused, a decayed one has no position.
//
// The references are tests/node/fixtures/iss-reference.mjs (tools/iss-reference.mjs). The limits of
// 0.001 m and 5 km are the module's accuracy requirements; the velocity bound is the measured worst
// case rounded outwards.
import { test } from "node:test";
import assert from "node:assert/strict";

import { checkedElements, initOrbit, parseCsv, parseEpoch, propagate, propagateMinutes } from "../../package/contents/ui/sgp4.mjs";
import { ELEMENT_SETS, NASA, VERIFICATION } from "./fixtures/iss-reference.mjs";
import { applyMatrix, j2000ToTeme } from "./iss-frames.mjs";

const MINUTE = 60000, DAY = 86400000;
/** Largest position difference from the published points, km. */
const MAX_VERIFICATION_KM = 1e-6;
/** Largest velocity difference from the published points, km/s (measured, rounded outwards). */
const MAX_VERIFICATION_KM_S = 1e-9;
/** Largest distance from NASA's trajectory in its first day, km. */
const MAX_NASA_KM = 5;

const LIVE = ELEMENT_SETS[ELEMENT_SETS.length - 1].elements;
const changed = (changes) => Object.assign({}, LIVE, changes);

test("the published verification cases of the near-Earth satellites", (t) => {
    let worst = 0, worstV = 0;
    for (const { elements, points } of VERIFICATION) {
        const orbit = initOrbit(elements);
        for (const [minutes, x, y, z, vx, vy, vz] of points) {
            const s = propagateMinutes(orbit, minutes);
            assert.notEqual(s, null, elements.catalog + " at " + minutes + " min");
            worst = Math.max(worst, Math.hypot(s.x - x, s.y - y, s.z - z));
            worstV = Math.max(worstV, Math.hypot(s.vx - vx, s.vy - vy, s.vz - vz));
        }
    }
    t.diagnostic(`largest difference ${(worst * 1000).toExponential(2)} m, ${(worstV * 1e6).toExponential(2)} mm/s`);
    assert.ok(worst <= MAX_VERIFICATION_KM, worst + " km");
    assert.ok(worstV <= MAX_VERIFICATION_KM_S, worstV + " km/s");
});

test("an instant gives the state of its minutes after the epoch, as Unix ms and as Date", () => {
    const orbit = initOrbit(LIVE);
    for (const ms of [LIVE.epochMs, Date.UTC(2026, 11, 22), Date.UTC(2026, 11, 25, 14, 3, 7, 21)]) {
        const expected = propagateMinutes(orbit, (ms - LIVE.epochMs) / MINUTE);
        assert.deepEqual(propagate(orbit, ms), expected);
        if (Number.isInteger(ms))
            assert.deepEqual(propagate(orbit, new Date(ms)), expected);
    }
});

test("an invalid instant throws TypeError", () => {
    const orbit = initOrbit(LIVE);
    for (const time of [NaN, Infinity, new Date(NaN), undefined, null, "2026-12-22"])
        assert.throws(() => propagate(orbit, time), TypeError);
    for (const minutes of [NaN, Infinity, undefined, "0"])
        assert.throws(() => propagateMinutes(orbit, minutes), TypeError);
});

test("NASA's trajectory in its first day", (t) => {
    const orbit = initOrbit(ELEMENT_SETS[NASA.set].elements);
    let worst = 0;
    for (const [ms, x, y, z] of NASA.states) {
        const s = propagate(orbit, ms), r = applyMatrix(j2000ToTeme(ms), [x, y, z]);
        worst = Math.max(worst, Math.hypot(s.x - r[0], s.y - r[1], s.z - r[2]));
    }
    t.diagnostic(`largest distance ${worst.toFixed(3)} km`);
    assert.ok(worst <= MAX_NASA_KM, worst + " km");
});

// --- CelesTrak's CSV answer --------------------------------------------------------------

/** An answer of CelesTrak for CATNR=25544 as a map from column to field. */
const FIELDS = {
    OBJECT_NAME: "ISS (ZARYA)", OBJECT_ID: "1998-067A", EPOCH: "2026-10-19T18:10:53.957280", MEAN_MOTION: "15.48944864",
    ECCENTRICITY: ".0006748", INCLINATION: "51.6325", RA_OF_ASC_NODE: "43.6462", ARG_OF_PERICENTER: "284.4745",
    MEAN_ANOMALY: "75.5495", EPHEMERIS_TYPE: "0", CLASSIFICATION_TYPE: "U", NORAD_CAT_ID: "25544", ELEMENT_SET_NO: "999",
    REV_AT_EPOCH: "59106", BSTAR: ".14619E-3", MEAN_MOTION_DOT: ".76E-4", MEAN_MOTION_DDOT: "0",
};
function csv(changes, end = "\r\n") {
    const fields = Object.assign({}, FIELDS, changes);
    return Object.keys(fields).join(",") + end + Object.values(fields).join(",") + end;
}

test("CelesTrak's CSV answer: every element, with either line end", () => {
    const expected = {
        catalog: 25544, epochMs: Date.UTC(2026, 9, 19, 18, 10, 53) + 957.28, bstar: 0.00014619,
        incl: 51.6325, raan: 43.6462, ecc: 0.0006748, argp: 284.4745, ma: 75.5495, n: 15.48944864,
    };
    assert.deepEqual(parseCsv(csv({})), expected);
    assert.deepEqual(parseCsv(csv({}, "\n")), expected);
    assert.deepEqual(parseCsv(csv({}).trimEnd()), expected);
});

test("the station's row is found among others", () => {
    const [header, row] = csv({}, "\n").split("\n"), other = csv({ NORAD_CAT_ID: "49044" }, "\n").split("\n")[1];
    assert.deepEqual(parseCsv([header, other, row, ""].join("\n")), parseCsv(csv({})));
    assert.equal(parseCsv([header, other, ""].join("\n")), null);
});

test("an epoch keeps its microseconds, and an impossible one is not read", () => {
    assert.equal(parseEpoch("2026-12-22T13:02:23.767296"), LIVE.epochMs);
    assert.equal(parseEpoch("2026-12-22T13:02:23Z"), Date.UTC(2026, 11, 22, 13, 2, 23));
    assert.equal(parseEpoch("2028-02-29T00:00:00"), Date.UTC(2028, 1, 29));
    for (const text of ["", "2026-12-22", "2026-12-22 13:02:23", "2026-13-01T00:00:00", "2026-02-30T00:00:00", "2026-02-29T00:00:00",
        "2026-00-10T00:00:00", "2026-01-00T00:00:00", "2026-12-22T25:00:00", "2026-12-22T24:00:00", "2026-12-22T13:60:00",
        "2026-12-22T13:02:61", "0050-01-01T00:00:00", "26356.54333064", undefined, null])
        assert.equal(parseEpoch(text), NaN, String(text));
});

test("everything that is not the station's orbit is refused", () => {
    const [header, row] = csv({}, "\n").split("\n");
    const without = (name) => {
        const fields = Object.assign({}, FIELDS);
        delete fields[name];
        return Object.keys(fields).join(",") + "\n" + Object.values(fields).join(",") + "\n";
    };
    const refused = {
        "empty text": "",
        "only line ends": "\r\n\r\n",
        "CelesTrak's text": "GP data has not updated since your last successful download of GROUP=active at 2026-12-22 22:33:00 UTC.",
        "an HTML page": "<!DOCTYPE html>\n<html><head><title>403 - Forbidden</title></head>\n<body>Access is denied, 25544</body></html>\n",
        "a two-line set": "ISS (ZARYA)\n1 25544U 98067A   26356.54333064  .00006623  00000+0  12407-3 0  9993\n2 25544  51.6323  87.8343 0006760 155.6488 204.4821 15.49957443600953\n",
        "a header without a row": header + "\n",
        "a row without a header": row + "\n",
        "a cut row": header + "\n" + row.slice(0, row.lastIndexOf(",")) + "\n",
        "a row with a field too many": header + "\n" + row + ",0\n",
        "another satellite": csv({ NORAD_CAT_ID: "49044" }),
        "text in a number": csv({ RA_OF_ASC_NODE: "43.6462x" }),
        "a word for a number": csv({ BSTAR: "none" }),
        "Infinity": csv({ BSTAR: "Infinity" }),
        "a number too large": csv({ BSTAR: "1E999" }),
        "an unreadable epoch": csv({ EPOCH: "yesterday" }),
        "an impossible epoch": csv({ EPOCH: "2026-02-30T18:10:53.957280" }),
        "mean motion at the lower limit": csv({ MEAN_MOTION: "15" }),
        "mean motion at the upper limit": csv({ MEAN_MOTION: "16.5" }),
        "inclination at the lower limit": csv({ INCLINATION: "51" }),
        "inclination at the upper limit": csv({ INCLINATION: "52.5" }),
        "eccentricity at the limit": csv({ ECCENTRICITY: ".02" }),
        "negative eccentricity": csv({ ECCENTRICITY: "-.0001" }),
    };
    for (const name of ["EPOCH", "MEAN_MOTION", "ECCENTRICITY", "INCLINATION", "RA_OF_ASC_NODE", "ARG_OF_PERICENTER", "MEAN_ANOMALY", "NORAD_CAT_ID", "BSTAR"]) {
        refused["no column " + name] = without(name);
        refused["an empty " + name] = csv({ [name]: "" });
        refused["a blank " + name] = csv({ [name]: " " });
    }
    for (const [name, text] of Object.entries(refused))
        assert.equal(parseCsv(text), null, name);
    for (const value of [undefined, null, 25544, {}, [csv({})]])
        assert.equal(parseCsv(value), null);
});

test("orbits just inside the limits are accepted", () => {
    for (const changes of [{ MEAN_MOTION: "15.0001" }, { MEAN_MOTION: "16.4999" }, { INCLINATION: "51.0001" }, { INCLINATION: "52.4999" }, { ECCENTRICITY: "0" }, { ECCENTRICITY: ".0199999" }])
        assert.notEqual(parseCsv(csv(changes)), null, JSON.stringify(changes));
});

// --- An element set by itself --------------------------------------------------------------

test("checkedElements: the station's set is returned itself, anything else is null", () => {
    const read = parseCsv(csv({}));
    const set = (changes) => Object.assign({}, read, changes);
    assert.equal(checkedElements(read), read);
    const frozen = Object.freeze(set({}));
    assert.equal(checkedElements(frozen), frozen);
    assert.deepEqual(Object.keys(read).sort(), ["argp", "bstar", "catalog", "ecc", "epochMs", "incl", "ma", "n", "raan"]);
    for (const key of Object.keys(read)) {
        const without = set({});
        delete without[key];
        assert.equal(checkedElements(without), null, "no " + key);
        for (const value of [String(read[key]), NaN, Infinity, -Infinity, null, undefined, true, [read[key]]])
            assert.equal(checkedElements(set({ [key]: value })), null, key + ": " + String(value));
    }
    for (const changes of [{ catalog: 49044 }, { n: 15 }, { n: 14 }, { n: 16.5 }, { n: 17 }, { incl: 51 }, { incl: 50 }, { incl: 52.5 },
        { incl: 53 }, { ecc: 0.02 }, { ecc: 0.5 }, { ecc: -0.0001 }])
        assert.equal(checkedElements(set(changes)), null, JSON.stringify(changes));
    for (const changes of [{ n: 15.0001 }, { n: 16.4999 }, { incl: 51.0001 }, { incl: 52.4999 }, { ecc: 0 }, { ecc: 0.0199999 },
        { bstar: -1e-4 }, { raan: -43 }, { argp: -284 }, { ma: -75 }, { epochMs: -1.5 }])
        assert.notEqual(checkedElements(set(changes)), null, JSON.stringify(changes));
    for (const value of [undefined, null, 25544, "25544", true, [], {}])
        assert.equal(checkedElements(value), null, JSON.stringify(value));
});

// --- Limits of the model -----------------------------------------------------------------

test("initOrbit refuses elements outside the near-Earth model", () => {
    const refused = [null, undefined, 25544, {}, changed({ n: 2.00561730 }), changed({ n: 6.4 }), changed({ n: 0 }), changed({ ecc: 1 }), changed({ ecc: -0.001 })];
    for (const key of ["epochMs", "bstar", "incl", "raan", "ecc", "argp", "ma", "n"])
        refused.push(changed({ [key]: NaN }), changed({ [key]: Infinity }), changed({ [key]: "1" }), changed({ [key]: undefined }));
    for (const elements of refused)
        assert.throws(() => initOrbit(elements), RangeError, JSON.stringify(elements));
});

test("a decayed satellite has no position, however long ago it decayed", () => {
    // A drag a hundred times the station's.
    const orbit = initOrbit(changed({ bstar: LIVE.bstar * 100 }));
    assert.notEqual(propagate(orbit, LIVE.epochMs), null);
    for (const days of [60, 100, 300, 1000, 10000])
        assert.equal(propagate(orbit, LIVE.epochMs + days * DAY), null, days + " days");
});
