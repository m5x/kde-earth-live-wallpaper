// SPDX-License-Identifier: MIT
// Proof that Qt Quick imports the package's ISS modules (sgp4.mjs, iss.mjs and isspasses.mjs, the
// same files the Node tests import) and that they meet the same references within the same bounds in
// Qt's JavaScript engine: the published SGP4 cases, NASA's trajectory, JPL Horizons' points under
// the station and the independent prediction of visible passes (tests/node/fixtures/iss-reference.mjs).
// Where a test compares with Node, the expected values are what the modules return under Node for the
// same inputs.
import QtQuick
import QtTest
import "../../package/contents/ui/astronomy.mjs" as Astronomy
import "../../package/contents/ui/sgp4.mjs" as Sgp4
import "../../package/contents/ui/iss.mjs" as Iss
import "../../package/contents/ui/isspasses.mjs" as IssPasses
import "../node/fixtures/iss-reference.mjs" as Reference
import "../node/iss-frames.mjs" as Frames

TestCase {
    name: "Iss"

    readonly property real minuteMs: 60000
    readonly property real dayMs: 86400000

    function orbitOf(index) {
        return Sgp4.initOrbit(Reference.ELEMENT_SETS[index].elements);
    }

    function compare9(actual, expected, scale, what) {
        verify(Math.abs(actual - expected) <= 1e-9 * scale, what + ": " + actual + " (Node " + expected + ")");
    }

    function compareVector(v, expected, what) {
        const length = Math.hypot(expected[0], expected[1], expected[2]);
        compare9(v.x, expected[0], length, what + ".x");
        compare9(v.y, expected[1], length, what + ".y");
        compare9(v.z, expected[2], length, what + ".z");
    }

    function test_verificationCases() {
        let worst = 0, worstV = 0;
        for (const { elements, points } of Reference.VERIFICATION) {
            const orbit = Sgp4.initOrbit(elements);
            for (const p of points) {
                const s = Sgp4.propagateMinutes(orbit, p[0]);
                verify(s !== null, elements.catalog + " at " + p[0] + " min");
                worst = Math.max(worst, Math.hypot(s.x - p[1], s.y - p[2], s.z - p[3]));
                worstV = Math.max(worstV, Math.hypot(s.vx - p[4], s.vy - p[5], s.vz - p[6]));
            }
        }
        verify(worst <= 1e-6, "position: " + worst + " km");
        verify(worstV <= 1e-9, "velocity: " + worstV + " km/s");
    }

    function test_nasaTrajectory() {
        const orbit = orbitOf(Reference.NASA.set);
        for (const state of Reference.NASA.states) {
            const s = Sgp4.propagate(orbit, new Date(state[0]));
            const r = Frames.applyMatrix(Frames.j2000ToTeme(state[0]), [state[1], state[2], state[3]]);
            const distance = Math.hypot(s.x - r[0], s.y - r[1], s.z - r[2]);
            verify(distance <= 5, state[0] + ": " + distance + " km");
        }
    }

    function test_subPoints() {
        const orbits = Reference.ELEMENT_SETS.map((set, i) => orbitOf(i));
        let worst = 0;
        for (const [ms, lat, lon, set] of Reference.SUB_POINTS) {
            const g = Iss.geodetic(Iss.stationAt(orbits[set], ms).pos);
            const a = Astronomy.latLonToVec(g.lat, g.lon), b = Astronomy.latLonToVec(lat, lon);
            worst = Math.max(worst, Math.hypot(a.x - b.x, a.y - b.y, a.z - b.z) * Astronomy.BODY_RADII_KM.earth);
        }
        verify(worst <= 5, "sub-points: " + worst + " km");
    }

    function test_passes_data() {
        return Reference.PASSES.places.map((place) => ({ tag: place.name, place: place }));
    }

    function test_passes(data) {
        const place = data.place, orbit = orbitOf(Reference.PASSES.set);
        const found = [];
        let t = Reference.PASSES.from;
        for (;;) {
            const p = IssPasses.nextPass(orbit, place.lat, place.lon, t);
            if (p === null || p.start >= Reference.PASSES.to)
                break;
            found.push(p);
            t = p.end + 20 * minuteMs;
        }
        compare(found.length, place.passes.length);
        found.forEach((p, i) => {
            const expected = place.passes[i];
            verify(Math.abs(p.start - expected.start) <= 10000, "start of pass " + i + ": " + (p.start - expected.start) + " ms");
            verify(Math.abs(p.end - expected.end) <= 10000, "end of pass " + i + ": " + (p.end - expected.end) + " ms");
            verify(Math.abs(p.maxElevation - expected.maxElevation) <= 1, "highest elevation of pass " + i + ": " + p.maxElevation);
        });
    }

    function test_csv() {
        const header = "OBJECT_NAME,OBJECT_ID,EPOCH,MEAN_MOTION,ECCENTRICITY,INCLINATION,RA_OF_ASC_NODE,ARG_OF_PERICENTER,"
            + "MEAN_ANOMALY,EPHEMERIS_TYPE,CLASSIFICATION_TYPE,NORAD_CAT_ID,ELEMENT_SET_NO,REV_AT_EPOCH,BSTAR,MEAN_MOTION_DOT,MEAN_MOTION_DDOT";
        const row = "ISS (ZARYA),1998-067A,2026-10-19T18:10:53.957280,15.48944864,.0006748,51.6325,43.6462,284.4745,75.5495,0,U,25544,999,59106,.14619E-3,.76E-4,0";
        compare(JSON.stringify(Sgp4.parseCsv(header + "\r\n" + row + "\r\n")), JSON.stringify({
            catalog: 25544, epochMs: 1792433453957.28, bstar: 0.00014619, incl: 51.6325, raan: 43.6462,
            ecc: 0.0006748, argp: 284.4745, ma: 75.5495, n: 15.48944864
        }));
        const refused = ["", header, header + "\n" + row.replace(",51.6325,", ",,"), header + "\n" + row.replace("15.48944864", "NaN"),
            header + "\n" + row.replace("2026-10-19", "2026-10-32"), header + "\n" + row.slice(0, -2), header + "\n" + row.replace("25544", "49044"),
            "GP data has not updated since your last successful download"];
        for (const text of refused)
            compare(Sgp4.parseCsv(text), null, text);
        compare(Sgp4.parseCsv(undefined), null);
    }

    function test_fallbackOrbit() {
        const epoch = Iss.FALLBACK_ELEMENTS.epochMs, end = epoch + 20 * 365.25 * dayMs;
        for (let ms = epoch; ms <= end; ms += 997.3 * minuteMs) {
            const altKm = Iss.geodetic(Iss.stationAt(Iss.FALLBACK_ORBIT, ms).pos).altKm;
            verify(altKm >= 412 && altKm <= 440, new Date(ms).toISOString() + ": " + altKm + " km");
        }
    }

    function test_ageLimit() {
        const elements = Reference.ELEMENT_SETS[Reference.PASSES.set].elements;
        verify(Iss.usableOrbit(elements, Math.floor(elements.epochMs) + 14 * dayMs) !== null);
        compare(Iss.usableOrbit(elements, Math.ceil(elements.epochMs) + 14 * dayMs), null);
        compare(Iss.usableOrbit({}, elements.epochMs), null);
        compare(Iss.usableOrbit(null, elements.epochMs), null);
    }

    // The fallback orbit at 2026-12-23T09:46:00Z.
    readonly property real instant: 1798019160000

    function test_shownPlace() {
        const g = Iss.geodetic(Iss.stationAt(Iss.FALLBACK_ORBIT, instant).pos);
        compare9(g.lat, 28.862964957271142, 28.9, "lat");
        compare9(g.lon, -0.6158811236657477, 1, "lon");
        compare9(g.altKm, 413.8048742804645, 413.8, "altKm");
        const s = Iss.stationShown(Iss.FALLBACK_ORBIT, instant);
        compareVector(s.pos, [0.9325420581806512, 0.5140343813940079, 0.010024423734900081], "pos");
        compareVector(s.vel, [0.00041902106340646617, -0.0007477679298814044, -0.0007777859004645445], "vel");
    }

    function test_viewParams_data() {
        const chase = { lat: 34.094548462020015, lon: -8.603237340192367, zoom: 3.071300368486807, pitch: 56.59846439641943,
            heading: 127.85940668680344, tilt: -0.4076204822962683, fov: 50, shiftX: 0, shiftY: 0 };
        const above = { lat: 30.218206512284393, lon: -2.06207756215942, zoom: 2.590803955914486, pitch: 4.993561980424445,
            heading: 136.76776257248108, tilt: 0, fov: 40, shiftX: 0, shiftY: 0 };
        return [
            { tag: "ISS Chase 3840×2160", view: "issChase", w: 3840, h: 2160, expected: chase },
            { tag: "ISS Chase 2160×3840", view: "issChase", w: 2160, h: 3840, expected: chase },
            { tag: "Above the ISS 3840×2160", view: "issAbove", w: 3840, h: 2160, expected: above },
            { tag: "Above the ISS 2160×3840", view: "issAbove", w: 2160, h: 3840, expected: above }
        ];
    }

    function test_viewParams(data) {
        const p = Iss.issViewParams(data.view, Iss.stationShown(Iss.FALLBACK_ORBIT, instant), data.w, data.h);
        for (const key of ["lat", "lon", "zoom", "pitch", "heading", "tilt", "fov", "shiftX", "shiftY"])
            compare9(p[key], data.expected[key], Math.max(1, Math.abs(data.expected[key])), key);
    }
}
