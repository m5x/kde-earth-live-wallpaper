// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/config.mjs: the configuration-to-camera rule (view, Side View
// on the left, fine-tuning with per-parameter fallback, place, orbit speed, motion), number
// parsing, clamping to the ranges, hostile values, the writes of the settings-page contract and
// the renderer-safety layer. Expected camera values are taken from camera.mjs VIEWS.
import { test } from "node:test";
import assert from "node:assert/strict";

import * as config from "../../package/contents/ui/config.mjs";
import { VIEWS, shaderUniforms, globeScreenRect, EARTH_MOON_VIEW, ISS_VIEW_IDS, placesOwnCamera } from "../../package/contents/ui/camera.mjs";
import { redrawIntervalMs, cameraLonAt, DEFAULT_ORBIT_SPEED, DEFAULT_MAX_FPS, MAXIMUM_QUALITY_FPS } from "../../package/contents/ui/pacing.mjs";
import { BODY_IDS } from "../../package/contents/ui/astronomy.mjs";
import { BODY_PLACES } from "../../package/contents/ui/bodylook.mjs";

const KEYS = config.CAMERA_KEYS;
const ENTRIES = config.CAMERA_ENTRIES;
const HOSTILE = ["abc", "", "  ", NaN, Infinity, -Infinity, null, undefined, true, false, {}, [], [1], 1e308, -1e308];

function cameraOf(viewId) {
    const v = VIEWS[viewId];
    return Object.fromEntries(KEYS.map((k) => [k, v[k]]));
}

function allFinite(value, path = "") {
    if (typeof value === "number") {
        assert.ok(Number.isFinite(value), `non-finite number at ${path}: ${value}`);
        return;
    }
    if (value && typeof value === "object")
        for (const [k, v] of Object.entries(value)) allFinite(v, `${path}.${k}`);
}

test("absent entries give the defaults: Whole Earth, not tuned, no place, orbit 0.4, fixed", () => {
    for (const values of [{}, undefined, null, 42, "x"]) {
        const s = config.settingsFromValues(values);
        assert.equal(s.view, "wholeEarth");
        assert.equal(s.viewId, "wholeEarth");
        assert.deepEqual(s.camera, cameraOf("wholeEarth"));
        assert.equal(s.fineTuned, false);
        assert.deepEqual(s.place, { chosen: false, name: "", lat: 0, lon: 0 });
        assert.equal(s.orbitSpeed, 0.4);
        assert.equal(s.motion, "fixed");
    }
});

test("each configuration view selects its camera values", () => {
    assert.deepEqual(config.CONFIG_VIEWS, ["wholeEarth", "closeUp", "horizon", "sideView", "farOut", "issChase", "issAbove",
        "earthMoon"]);
    for (const view of config.CONFIG_VIEWS) {
        const s = config.settingsFromValues({ View: view });
        assert.equal(s.view, view);
        assert.equal(s.viewId, view);
        assert.deepEqual(s.camera, cameraOf(placesOwnCamera(view) ? "wholeEarth" : view));
    }
});

test("the Earth & Moon view: never fine-tuned, the Whole Earth values kept unused", () => {
    assert.equal(EARTH_MOON_VIEW, "earthMoon");
    const stored = { View: "earthMoon", FineTuned: true, Zoom: 3, Pitch: 40, Heading: 90, Tilt: -10, Fov: 50, ShiftX: 1, ShiftY: -1,
        SideViewLeft: true };
    for (const values of [{ View: "earthMoon" }, stored, Object.assign({}, stored, { Zoom: "abc", Fov: Infinity })]) {
        const s = config.settingsFromValues(values);
        assert.equal(s.view, "earthMoon");
        assert.equal(s.viewId, "earthMoon", "SideViewLeft does not mirror it");
        assert.equal(s.fineTuned, false, "FineTuned is ignored in the view");
        assert.deepEqual(s.camera, cameraOf("wholeEarth"));
    }
    assert.deepEqual(config.selectViewWrites("earthMoon"), { View: "earthMoon", FineTuned: false });
    // Leaving the view restores the stored fine-tuning.
    const back = config.settingsFromValues(Object.assign({}, stored, { View: "closeUp" }));
    assert.equal(back.fineTuned, true);
    assert.equal(back.camera.zoom, 3);
});

test("the ISS views: never fine-tuned, the Whole Earth values kept unused; another body shows Whole Earth", () => {
    assert.deepEqual(ISS_VIEW_IDS, ["issChase", "issAbove"]);
    for (const view of ISS_VIEW_IDS) {
        const stored = { View: view, FineTuned: true, Zoom: 3, Pitch: 40, Heading: 90, Tilt: -10, Fov: 50, ShiftX: 1, ShiftY: -1,
            SideViewLeft: true };
        for (const values of [{ View: view }, stored, Object.assign({}, stored, { Zoom: "abc", Fov: Infinity }),
            Object.assign({}, stored, { Iss: false, IssPath: false })]) {
            const s = config.settingsFromValues(values);
            assert.equal(s.view, view);
            assert.equal(s.viewId, view, "SideViewLeft does not mirror it");
            assert.equal(s.fineTuned, false, "FineTuned is ignored in the view");
            assert.deepEqual(s.camera, cameraOf("wholeEarth"));
        }
        assert.deepEqual(config.selectViewWrites(view), { View: view, FineTuned: false });
        // Leaving the view restores the stored fine-tuning.
        const back = config.settingsFromValues(Object.assign({}, stored, { View: "closeUp" }));
        assert.equal(back.fineTuned, true);
        assert.deepEqual(back.camera, { zoom: 3, pitch: 40, heading: 90, tilt: -10, fov: 50, shiftX: 1, shiftY: -1 });

        for (const body of config.CONFIG_BODIES.filter((id) => id !== "earth")) {
            const s = config.settingsFromValues(Object.assign({}, stored, { Body: body }));
            assert.equal(s.view, view, body + ": the stored view is kept");
            assert.equal(s.viewId, "wholeEarth", body);
            assert.equal(s.fineTuned, false, body);
            assert.deepEqual(s.camera, cameraOf("wholeEarth"), body);
        }
    }
});

test("Body: the Earth by default, the ten bodies accepted exactly, anything else the Earth", () => {
    assert.deepEqual(config.CONFIG_BODIES, ["earth", "moon", "mercury", "venus", "mars", "jupiter", "saturn", "uranus", "neptune", "sun"]);
    assert.equal(config.DEFAULT_BODY, "earth");
    for (const values of [{}, undefined, null, 42, "x"])
        assert.equal(config.settingsFromValues(values).body, "earth");
    for (const body of config.CONFIG_BODIES)
        assert.equal(config.settingsFromValues({ Body: body }).body, body);
    for (const bad of ["Earth", "MARS", " moon", "moon ", "Sun", "SUN", " sun", "pluto", "", "toString", "__proto__", 3, 1, 0, true, null, undefined,
        NaN, ["moon"], { moon: true }])
        assert.equal(config.settingsFromValues({ Body: bad }).body, "earth", String(bad));
});

test("Body with the Earth & Moon view: another body shows Whole Earth, the stored view kept", () => {
    for (const body of ["moon", "mars", "saturn"]) {
        const s = config.settingsFromValues({ Body: body, View: "earthMoon" });
        assert.equal(s.view, "earthMoon", "the stored view is kept for the settings page");
        assert.equal(s.viewId, "wholeEarth");
        assert.deepEqual(s.camera, cameraOf("wholeEarth"));
        assert.equal(s.fineTuned, false);
    }
    const earth = config.settingsFromValues({ Body: "earth", View: "earthMoon" });
    assert.equal(earth.viewId, EARTH_MOON_VIEW);
});

test("Body leaves every other field as without it", () => {
    const stored = { View: "horizon", FineTuned: true, Zoom: 3, Pitch: 40, Heading: 90, Tilt: -10, Fov: 50, ShiftX: 1, ShiftY: -1,
        PlaceChosen: true, PlaceName: "Oslo", PlaceLatitude: 59.91, PlaceLongitude: 10.75, OrbitSpeed: -1, Motion: "sun",
        MaximumQuality: true, InfoLine: true, NightSky: false, SkyLabels: true };
    const without = config.settingsFromValues(stored);
    assert.equal(without.body, "earth");
    assert.equal(without.bodyPlace, null);
    assert.equal(without.fineTuned, true);
    delete without.body;
    delete without.bodyPlace;
    for (const body of config.CONFIG_BODIES) {
        const s = config.settingsFromValues(Object.assign({ Body: body }, stored));
        assert.equal(s.body, body);
        assert.deepEqual(s.bodyPlace, body === "earth" ? null : body === "sun" ? { id: "", lat: 0, lon: 0 }
            : Object.assign({}, BODY_PLACES[body][0]), body + " first place");
        delete s.body;
        delete s.bodyPlace;
        // The stored Motion "sun" does not apply to the Sun, which shows the fallback, fixed.
        assert.deepEqual(s, body === "sun" ? Object.assign({}, without, { motion: "fixed" }) : without, body);
    }
});

test("unknown or non-string views fall back to Whole Earth", () => {
    for (const view of ["sideViewMirrored", "WholeEarth", "earthmoon", "earthMoon ", "IssChase", "iss-chase", "isschase", "issAbove ",
        "", 42, null, {}, ["closeUp"], ["earthMoon"],
        ["issChase"]]) {
        const s = config.settingsFromValues({ View: view });
        assert.equal(s.view, "wholeEarth", String(view));
        assert.deepEqual(s.camera, cameraOf("wholeEarth"));
    }
});

test("Side View on the left selects the mirrored preset; other views ignore SideViewLeft", () => {
    const left = config.settingsFromValues({ View: "sideView", SideViewLeft: true });
    assert.equal(left.viewId, "sideViewMirrored");
    assert.equal(left.camera.shiftX, -0.55);
    assert.equal(left.camera.tilt, -20);
    const right = config.settingsFromValues({ View: "sideView", SideViewLeft: false });
    assert.equal(right.viewId, "sideView");
    assert.equal(right.camera.shiftX, 0.55);
    assert.equal(config.settingsFromValues({ View: "sideView", SideViewLeft: "yes" }).viewId, "sideView");
    const closeUp = config.settingsFromValues({ View: "closeUp", SideViewLeft: true });
    assert.equal(closeUp.viewId, "closeUp");
    assert.deepEqual(closeUp.camera, cameraOf("closeUp"));
});

const STORED = { Zoom: 1.5, Pitch: 30, Heading: -45, Tilt: 10, Fov: 40, ShiftX: 0.3, ShiftY: -0.2 };

test("FineTuned not exactly true ignores the stored values", () => {
    for (const fineTuned of [false, undefined, "true", 1]) {
        const s = config.settingsFromValues(Object.assign({ View: "horizon", FineTuned: fineTuned }, STORED));
        assert.equal(s.fineTuned, false);
        assert.deepEqual(s.camera, cameraOf("horizon"));
    }
});

test("FineTuned true uses the stored values", () => {
    const s = config.settingsFromValues(Object.assign({ View: "horizon", FineTuned: true }, STORED));
    assert.equal(s.fineTuned, true);
    assert.deepEqual(s.camera, { zoom: 1.5, pitch: 30, heading: -45, tilt: 10, fov: 40, shiftX: 0.3, shiftY: -0.2 });
});

test("a rejected stored value falls back to the view's value of that parameter only", () => {
    for (const key of KEYS) {
        for (const bad of HOSTILE.filter((h) => typeof h !== "number" || !Number.isFinite(h))) {
            const values = Object.assign({ View: "closeUp", FineTuned: true }, STORED, { [ENTRIES[key]]: bad });
            const s = config.settingsFromValues(values);
            assert.equal(s.camera[key], VIEWS.closeUp[key], `${key} = ${String(bad)}`);
            for (const other of KEYS.filter((k) => k !== key))
                assert.equal(s.camera[other], STORED[ENTRIES[other]]);
        }
    }
});

test("stored values are clamped to the ranges at both ends", () => {
    assert.deepEqual(config.RANGES.zoom, [0.15, 8]);
    assert.deepEqual(config.RANGES.pitch, [0, 85]);
    assert.deepEqual(config.RANGES.heading, [-180, 180]);
    assert.deepEqual(config.RANGES.tilt, [-60, 60]);
    assert.deepEqual(config.RANGES.fov, [12, 75]);
    assert.deepEqual(config.RANGES.shiftX, [-1.5, 1.5]);
    assert.deepEqual(config.RANGES.shiftY, [-1.5, 1.5]);
    for (const key of KEYS) {
        const [lo, hi] = config.RANGES[key];
        const below = config.settingsFromValues({ FineTuned: true, [ENTRIES[key]]: lo - 100 });
        const above = config.settingsFromValues({ FineTuned: true, [ENTRIES[key]]: hi + 100 });
        const huge = config.settingsFromValues({ FineTuned: true, [ENTRIES[key]]: 1e308 });
        assert.equal(below.camera[key], lo, key);
        assert.equal(above.camera[key], hi, key);
        assert.equal(huge.camera[key], hi, key);
        assert.equal(config.settingsFromValues({ FineTuned: true, [ENTRIES[key]]: lo }).camera[key], lo);
        assert.equal(config.settingsFromValues({ FineTuned: true, [ENTRIES[key]]: hi }).camera[key], hi);
    }
});

test("toFiniteNumber accepts finite numbers and numeric strings only", () => {
    assert.equal(config.toFiniteNumber(1.5), 1.5);
    assert.equal(config.toFiniteNumber("1.5"), 1.5);
    assert.equal(config.toFiniteNumber(" -2 "), -2);
    assert.equal(config.toFiniteNumber("1e3"), 1000);
    assert.equal(config.toFiniteNumber(0), 0);
    for (const bad of ["abc", "", "  ", "1.5x", NaN, Infinity, -Infinity, "Infinity", null, undefined, true, false, {}, [], [1], "1e400"])
        assert.equal(config.toFiniteNumber(bad), null, String(bad));
    const s = config.settingsFromValues({ FineTuned: true, Zoom: "1.5", OrbitSpeed: "-1" });
    assert.equal(s.camera.zoom, 1.5);
    assert.equal(s.orbitSpeed, -1);
});

test("hostile values never produce a non-finite number anywhere", () => {
    const names = ["View", "SideViewLeft", "FineTuned", ...Object.values(ENTRIES), "PlaceChosen", "PlaceName",
        "PlaceLatitude", "PlaceLongitude", "OrbitSpeed", "Motion"];
    for (const bad of HOSTILE) {
        const all = Object.fromEntries(names.map((n) => [n, bad]));
        allFinite(config.settingsFromValues(all));
        allFinite(config.settingsFromValues(Object.assign({}, all, { FineTuned: true, PlaceChosen: true })));
        for (const name of names) {
            const s = config.settingsFromValues({ FineTuned: true, PlaceChosen: true, PlaceLatitude: 1, PlaceLongitude: 2, [name]: bad });
            allFinite(s);
        }
    }
});

test("a chosen place is used with latitude clamped and longitude wrapped", () => {
    const s = config.settingsFromValues({ PlaceChosen: true, PlaceName: "Oslo", PlaceLatitude: 59.91, PlaceLongitude: 10.75 });
    assert.deepEqual(s.place, { chosen: true, name: "Oslo", lat: 59.91, lon: 10.75 });
    assert.equal(config.settingsFromValues({ PlaceChosen: true, PlaceLatitude: 95, PlaceLongitude: 0 }).place.lat, 90);
    assert.equal(config.settingsFromValues({ PlaceChosen: true, PlaceLatitude: -1e308, PlaceLongitude: 0 }).place.lat, -90);
    assert.equal(config.settingsFromValues({ PlaceChosen: true, PlaceLatitude: 0, PlaceLongitude: 190 }).place.lon, -170);
    assert.equal(config.settingsFromValues({ PlaceChosen: true, PlaceLatitude: 0, PlaceLongitude: "-190" }).place.lon, 170);
    assert.equal(config.settingsFromValues({ PlaceChosen: true, PlaceLatitude: 0, PlaceLongitude: 1e20 }).place.chosen, true);
    assert.ok(Number.isFinite(config.settingsFromValues({ PlaceChosen: true, PlaceLatitude: 0, PlaceLongitude: 1e20 }).place.lon));
    assert.equal(config.settingsFromValues({ PlaceChosen: true, PlaceName: 7, PlaceLatitude: 1, PlaceLongitude: 2 }).place.name, "");
});

test("a place with a rejected coordinate, or not chosen, is not chosen", () => {
    for (const bad of HOSTILE.filter((h) => config.toFiniteNumber(h) === null)) {
        assert.equal(config.settingsFromValues({ PlaceChosen: true, PlaceLatitude: bad, PlaceLongitude: 10 }).place.chosen, false);
        assert.equal(config.settingsFromValues({ PlaceChosen: true, PlaceLatitude: 10, PlaceLongitude: bad }).place.chosen, false);
    }
    for (const chosen of [false, "true", 1, undefined])
        assert.equal(config.settingsFromValues({ PlaceChosen: chosen, PlaceLatitude: 1, PlaceLongitude: 2 }).place.chosen, false);
});

test("orbit speed is clamped, rejected values give the default; motion is validated", () => {
    assert.deepEqual(config.RANGES.orbitSpeed, [-3, 3]);
    assert.equal(config.settingsFromValues({ OrbitSpeed: 5 }).orbitSpeed, 3);
    assert.equal(config.settingsFromValues({ OrbitSpeed: -5 }).orbitSpeed, -3);
    assert.equal(config.settingsFromValues({ OrbitSpeed: 1.2 }).orbitSpeed, 1.2);
    assert.equal(config.settingsFromValues({ OrbitSpeed: "fast" }).orbitSpeed, DEFAULT_ORBIT_SPEED);
    for (const motion of ["orbit", "fixed", "sun"])
        assert.equal(config.settingsFromValues({ Motion: motion }).motion, motion);
    for (const motion of ["Orbit", "", {}, 3, null])
        assert.equal(config.settingsFromValues({ Motion: motion }).motion, "fixed");
});

test("maximum quality sets the frame-rate cap to 60, the info line flag follows InfoLine; others are off", () => {
    for (const values of [{}, undefined, null, { MaximumQuality: false, InfoLine: false }]) {
        const s = config.settingsFromValues(values);
        assert.equal(s.maxFps, DEFAULT_MAX_FPS);
        assert.equal(s.infoLine, false);
    }
    assert.equal(DEFAULT_MAX_FPS, 30);
    assert.equal(MAXIMUM_QUALITY_FPS, 60);
    const on = config.settingsFromValues({ MaximumQuality: true, InfoLine: true });
    assert.equal(on.maxFps, 60);
    assert.equal(on.infoLine, true);
    for (const hostile of ["true", 1, {}, [], "yes", null, NaN]) {
        const s = config.settingsFromValues({ MaximumQuality: hostile, InfoLine: hostile });
        assert.equal(s.maxFps, 30, "MaximumQuality " + String(hostile));
        assert.equal(s.infoLine, false, "InfoLine " + String(hostile));
    }
});

test("the night sky is on unless NightSky is the boolean false", () => {
    for (const values of [{}, undefined, null, { NightSky: true }])
        assert.equal(config.settingsFromValues(values).nightSky, true, JSON.stringify(values));
    for (const hostile of [0, "", "false", null, NaN, {}])
        assert.equal(config.settingsFromValues({ NightSky: hostile }).nightSky, true, "NightSky " + String(hostile));
    assert.equal(config.settingsFromValues({ NightSky: false }).nightSky, false);
});

test("the constellations are on only for SkyLabels the boolean true", () => {
    for (const values of [{}, undefined, null, { SkyLabels: false }])
        assert.equal(config.settingsFromValues(values).skyLabels, false, JSON.stringify(values));
    for (const hostile of [1, "true", "yes", NaN, {}])
        assert.equal(config.settingsFromValues({ SkyLabels: hostile }).skyLabels, false, "SkyLabels " + String(hostile));
    assert.equal(config.settingsFromValues({ SkyLabels: true }).skyLabels, true);
});

test("the settings-page writes: select a view, reset to the view, start fine-tuning", () => {
    assert.deepEqual(config.selectViewWrites("closeUp"), { View: "closeUp", FineTuned: false });
    assert.deepEqual(config.selectViewWrites("sideView", true), { View: "sideView", FineTuned: false, SideViewLeft: true });
    assert.deepEqual(config.resetToViewWrites(), { FineTuned: false });
    const start = config.startFineTuningWrites({ View: "sideView", SideViewLeft: true });
    assert.deepEqual(start, { Zoom: 1.25, Pitch: 0, Heading: 0, Tilt: -20, Fov: 30, ShiftX: -0.55, ShiftY: 0, FineTuned: true });
    // Applying the writes leaves the camera unchanged.
    const before = config.settingsFromValues({ View: "sideView", SideViewLeft: true });
    const after = config.settingsFromValues(Object.assign({ View: "sideView", SideViewLeft: true }, start));
    assert.deepEqual(after.camera, before.camera);
    assert.deepEqual(config.startFineTuningWrites({ FineTuned: true, Zoom: 3 }), { FineTuned: true });
});

test("safeInputs keeps every camera input finite for the camera and the pacing maths", () => {
    const keys = ["placeLat", "placeLon", "zoom", "pitch", "heading", "tilt", "fov", "shiftX", "shiftY", "orbitSpeed", "sunOffset", "maxFps", "maxIntervalMs"];
    const bad = [NaN, Infinity, -Infinity, 0, -1, -1e308, 1e308, undefined];
    for (const key of keys) {
        for (const value of bad) {
            const s = config.safeInputs({ [key]: value });
            for (const k of keys) assert.ok(Number.isFinite(s[k]), `${key}=${value}: ${k}=${s[k]}`);
            assert.ok(s.maxFps > 0 && s.maxIntervalMs > 0 && s.zoom > 0 && s.fov > 0 && s.fov < 180);
            const params = { lat: s.placeLat, lon: s.placeLon, zoom: s.zoom, pitch: s.pitch, heading: s.heading, tilt: s.tilt, fov: s.fov, shiftX: s.shiftX, shiftY: s.shiftY };
            const rect = globeScreenRect(params, 1920, 1080);
            const u = shaderUniforms({ params: params, sunDir: { x: 1, y: 0, z: 0 }, width: 1920, height: 1080, devicePixelRatio: 1, rect: rect });
            allFinite(u, `${key}=${value}`);
            allFinite(rect);
            for (const motion of ["fixed", "orbit", "sun"]) {
                const interval = redrawIntervalMs({ motion: motion, speed: s.orbitSpeed, zoom: s.zoom, pitch: s.pitch, pixelWidth: 1920, pixelHeight: 1080, maxFps: s.maxFps, maxIntervalMs: s.maxIntervalMs });
                assert.ok(Number.isFinite(interval) && interval > 0);
            }
            const lon = cameraLonAt({ motion: "orbit", placeLon: s.placeLon, timeMs: 1e12 + 1e9, orbitOriginMs: 1e12, orbitBaseLon: s.placeLon, speed: s.orbitSpeed, subsolarLon: 0, sunOffset: s.sunOffset });
            assert.ok(Number.isFinite(lon));
        }
    }
});

test("safeInputs leaves values inside its limits unchanged", () => {
    const inputs = { placeLat: 28, placeLon: 10, zoom: 12, pitch: 75, heading: -200, tilt: 300, fov: 50, shiftX: 2, shiftY: -3, orbitSpeed: 6, sunOffset: -55, maxFps: 1e6, maxIntervalMs: 60000 };
    assert.deepEqual(config.safeInputs(inputs), inputs);
    assert.equal(config.safeInputs({ heading: 400 }).heading, 40);
    assert.equal(config.safeInputs({ placeLon: 190 }).placeLon, -170);
    assert.equal(config.safeInputs({ fov: 0 }).fov, 1);
    assert.equal(config.safeInputs({ fov: 180 }).fov, 179);
    assert.equal(config.safeInputs({ zoom: 0 }).zoom, 0.01);
});

// --- Other bodies: the motion "As seen from the Earth", the band animation, the place per body ----

test("defaults of the new entries: band animation off, no body place for the Earth, the first place for a body", () => {
    for (const values of [{}, undefined, null]) {
        const s = config.settingsFromValues(values);
        assert.equal(s.bandAnimation, false);
        assert.equal(s.bodyPlace, null);
    }
    for (const body of BODY_IDS) {
        const s = config.settingsFromValues({ Body: body });
        assert.equal(s.bandAnimation, false, body);
        assert.deepEqual(s.bodyPlace, Object.assign({}, BODY_PLACES[body][0]), body);
    }
});

test("the Sun: accepted exactly, Whole Earth for the Earth & Moon view, fixed and orbit only", () => {
    const sun = config.settingsFromValues({ Body: "sun" });
    assert.equal(sun.body, "sun");
    assert.equal(sun.viewId, "wholeEarth");
    assert.equal(sun.motion, "fixed");
    assert.deepEqual(sun.bodyPlace, { id: "", lat: 0, lon: 0 }, "the Sun's single place (0, 0)");
    assert.equal(sun.bandAnimation, false);
    assert.equal(config.settingsFromValues({}).body, "earth", "the default stays the Earth");

    // The Earth & Moon view acts as Whole Earth; the stored view is kept for the settings page.
    const em = config.settingsFromValues({ Body: "sun", View: "earthMoon", FineTuned: true, Zoom: 3 });
    assert.equal(em.view, "earthMoon");
    assert.equal(em.viewId, "wholeEarth");
    assert.deepEqual(em.camera, cameraOf("wholeEarth"));

    // Motions: fixed and orbit kept; "sun" and "fromEarth" act as fixed (the stored value stays).
    for (const motion of ["fixed", "orbit"])
        assert.equal(config.settingsFromValues({ Body: "sun", Motion: motion }).motion, motion);
    for (const motion of ["sun", "fromEarth", "Orbit", "", null, 3])
        assert.equal(config.settingsFromValues({ Body: "sun", Motion: motion }).motion, "fixed", String(motion));
    // A stored "sun" or "fromEarth" returns with a body it applies to.
    assert.equal(config.settingsFromValues({ Body: "earth", Motion: "sun" }).motion, "sun");
    assert.equal(config.settingsFromValues({ Body: "mars", Motion: "fromEarth" }).motion, "fromEarth");

    // FineTuned values apply to the Sun as to every body.
    const tuned = config.settingsFromValues({ Body: "sun", View: "closeUp", FineTuned: true, Zoom: 3, Pitch: 40, ShiftX: 9 });
    assert.equal(tuned.fineTuned, true);
    assert.equal(tuned.camera.zoom, 3);
    assert.equal(tuned.camera.pitch, 40);
    assert.equal(tuned.camera.shiftX, 1.5);
    assert.equal(tuned.camera.heading, cameraOf("closeUp").heading);

    // BodyPlaces is not read for the Sun and keeps the other bodies' entries.
    const places = JSON.stringify({ mars: { id: "olympusMons", lat: 18.65, lon: -133.8 }, sun: { id: "", lat: 40, lon: 40 } });
    assert.deepEqual(config.settingsFromValues({ Body: "sun", BodyPlaces: places }).bodyPlace, { id: "", lat: 0, lon: 0 });
    assert.deepEqual(config.settingsFromValues({ Body: "mars", BodyPlaces: places }).bodyPlace, { id: "olympusMons", lat: 18.65, lon: -133.8 });
    assert.throws(() => config.bodyPlacesWith({ BodyPlaces: places }, "sun", { id: "", lat: 0, lon: 0 }), RangeError);
    assert.deepEqual(JSON.parse(config.bodyPlacesWith({ BodyPlaces: places }, "moon", { id: "tycho", lat: -43.3, lon: -11.2 })),
        { moon: { id: "tycho", lat: -43.3, lon: -11.2 }, mars: { id: "olympusMons", lat: 18.65, lon: -133.8 } },
        "a stored sun entry is dropped");
});

test("fromEarth: valid for every body but the Earth, where it acts as fixed", () => {
    for (const body of BODY_IDS)
        assert.equal(config.settingsFromValues({ Body: body, Motion: "fromEarth" }).motion, "fromEarth", body);
    for (const values of [{ Motion: "fromEarth" }, { Body: "earth", Motion: "fromEarth" }, { Body: "sun", Motion: "fromEarth" }])
        assert.equal(config.settingsFromValues(values).motion, "fixed", JSON.stringify(values));
    for (const bad of ["FromEarth", "earth", "fromearth", "", null, 3])
        assert.equal(config.settingsFromValues({ Body: "mars", Motion: bad }).motion, "fixed", String(bad));
    for (const motion of ["orbit", "fixed", "sun"])
        assert.equal(config.settingsFromValues({ Body: "mars", Motion: motion }).motion, motion);
});

test("BandAnimation: on only with Jupiter and Saturn", () => {
    for (const body of config.CONFIG_BODIES) {
        const on = body === "jupiter" || body === "saturn";
        assert.equal(config.settingsFromValues({ Body: body, BandAnimation: true }).bandAnimation, on, body);
        assert.equal(config.settingsFromValues({ Body: body, BandAnimation: false }).bandAnimation, false, body);
        for (const bad of ["true", 1, null, undefined, {}])
            assert.equal(config.settingsFromValues({ Body: body, BandAnimation: bad }).bandAnimation, false, body + " " + String(bad));
    }
});

test("SunLiveImage: on unless exactly false; SunCheckInterval: 30, 60 or 180, anything else 30", () => {
    for (const values of [{}, undefined, null])
        assert.equal(config.settingsFromValues(values).sunLiveImage, true, String(values));
    assert.equal(config.settingsFromValues({ SunLiveImage: true }).sunLiveImage, true);
    assert.equal(config.settingsFromValues({ SunLiveImage: false }).sunLiveImage, false);
    for (const kept of ["false", 0, null, undefined, "", {}])
        assert.equal(config.settingsFromValues({ SunLiveImage: kept }).sunLiveImage, true, JSON.stringify(kept));

    assert.equal(config.settingsFromValues({}).sunCheckIntervalMin, 30, "missing");
    for (const [raw, expected] of [[30, 30], [60, 60], [180, 180], ["60", 60], [" 180 ", 180], [45, 30], [0, 30], [-30, 30],
        [NaN, 30], [null, 30], ["abc", 30], [Infinity, 30], [true, 30], [60.5, 30]])
        assert.equal(config.settingsFromValues({ SunCheckInterval: raw }).sunCheckIntervalMin, expected, JSON.stringify(raw));

    // Both are read whatever the body; only the Sun uses them, and no other setting changes.
    for (const body of config.CONFIG_BODIES) {
        const plain = config.settingsFromValues({ Body: body });
        const set = config.settingsFromValues({ Body: body, SunLiveImage: false, SunCheckInterval: 180 });
        assert.equal(set.sunLiveImage, false, body);
        assert.equal(set.sunCheckIntervalMin, 180, body);
        assert.deepEqual(Object.assign({}, set, { sunLiveImage: true, sunCheckIntervalMin: 30 }), plain, body);
    }
});

test("Auroras: on unless exactly false, read whatever the body", () => {
    for (const values of [{}, undefined, null])
        assert.equal(config.settingsFromValues(values).auroras, true, String(values));
    assert.equal(config.settingsFromValues({ Auroras: true }).auroras, true);
    assert.equal(config.settingsFromValues({ Auroras: false }).auroras, false);
    for (const kept of ["false", 0, null, undefined, "", 1, {}])
        assert.equal(config.settingsFromValues({ Auroras: kept }).auroras, true, JSON.stringify(kept));

    // Read whatever the body (only the Earth uses it), kept for when the Earth is shown again; no
    // other setting changes.
    for (const body of config.CONFIG_BODIES) {
        const plain = config.settingsFromValues({ Body: body });
        const off = config.settingsFromValues({ Body: body, Auroras: false });
        assert.equal(off.auroras, false, body);
        assert.deepEqual(Object.assign({}, off, { auroras: true }), plain, body);
    }
    assert.equal(config.settingsFromValues({ Body: "mars", Auroras: false }).auroras, false, "kept with another body");
});

test("FineClouds: on unless exactly false, read whatever the body and the cloud mode", () => {
    for (const values of [{}, undefined, null])
        assert.equal(config.settingsFromValues(values).fineClouds, true, String(values));
    assert.equal(config.settingsFromValues({ FineClouds: false }).fineClouds, false);
    for (const kept of [undefined, null, true, "false", 0, 1, "", {}])
        assert.equal(config.settingsFromValues({ FineClouds: kept }).fineClouds, true, JSON.stringify(kept));

    // The same with every body and cloud mode, and no other setting changes.
    for (const body of config.CONFIG_BODIES)
        for (const mode of ["live", "bundled", "off"]) {
            const plain = config.settingsFromValues({ Body: body, Clouds: mode });
            assert.equal(plain.fineClouds, true, body + " " + mode);
            const off = config.settingsFromValues({ Body: body, Clouds: mode, FineClouds: false });
            assert.equal(off.fineClouds, false, body + " " + mode);
            assert.deepEqual(Object.assign({}, off, { fineClouds: true }), plain, body + " " + mode);
        }
});

test("DetailTiles: on unless exactly false, read whatever the body", () => {
    for (const values of [{}, undefined, null])
        assert.equal(config.settingsFromValues(values).detailTiles, true, String(values));
    assert.equal(config.settingsFromValues({ DetailTiles: true }).detailTiles, true);
    assert.equal(config.settingsFromValues({ DetailTiles: false }).detailTiles, false);
    for (const kept of ["false", 0, null, undefined, "", 1, {}])
        assert.equal(config.settingsFromValues({ DetailTiles: kept }).detailTiles, true, JSON.stringify(kept));

    // The same with every body, and no other setting changes.
    for (const body of config.CONFIG_BODIES) {
        const plain = config.settingsFromValues({ Body: body });
        assert.equal(plain.detailTiles, true, body);
        const off = config.settingsFromValues({ Body: body, DetailTiles: false });
        assert.equal(off.detailTiles, false, body);
        assert.deepEqual(Object.assign({}, off, { detailTiles: true }), plain, body);
    }
});

test("Iss and IssPath: on unless exactly false, independent, read whatever the body", () => {
    for (const [entry, key] of [["Iss", "iss"], ["IssPath", "issPath"]]) {
        for (const values of [{}, undefined, null])
            assert.equal(config.settingsFromValues(values)[key], true, entry + " " + String(values));
        assert.equal(config.settingsFromValues({ [entry]: true })[key], true, entry);
        assert.equal(config.settingsFromValues({ [entry]: false })[key], false, entry);
        for (const kept of ["true", "false", 0, null, undefined, "", 1, {}])
            assert.equal(config.settingsFromValues({ [entry]: kept })[key], true, entry + " " + JSON.stringify(kept));
        // No other setting changes, the other of the two included, with any body and view.
        for (const body of config.CONFIG_BODIES) {
            for (const view of config.CONFIG_VIEWS) {
                const plain = config.settingsFromValues({ Body: body, View: view });
                const off = config.settingsFromValues({ Body: body, View: view, [entry]: false });
                assert.equal(off[key], false, entry + " " + body + " " + view);
                assert.deepEqual(Object.assign({}, off, { [key]: true }), plain, entry + " " + body + " " + view);
            }
        }
    }
});

test("BodyPlaces: every stored state", () => {
    const first = (body) => Object.assign({}, BODY_PLACES[body][0]);
    const mars = (raw) => config.settingsFromValues({ Body: "mars", BodyPlaces: raw }).bodyPlace;
    // Not a JSON object, or no usable entry for Mars: the first place.
    for (const raw of ["", "{", "[]", "[{\"mars\":{}}]", "null", "3", "\"mars\"", "{}", "{\"jupiter\":{\"id\":\"equator\",\"lat\":0,\"lon\":0}}",
        "{\"mars\":null}", "{\"mars\":[18,3]}", "{\"mars\":{\"id\":\"olympusMons\"}}",
        "{\"mars\":{\"id\":\"olympusMons\",\"lat\":\"18\",\"lon\":3}}",
        "{\"mars\":{\"id\":\"olympusMons\",\"lat\":1e999,\"lon\":3}}", undefined, null, 42, {}])
        assert.deepEqual(mars(raw), first("mars"), String(raw));
    // A named place.
    assert.deepEqual(mars("{\"mars\":{\"id\":\"olympusMons\",\"lat\":18.65,\"lon\":-133.8}}"), { id: "olympusMons", lat: 18.65, lon: -133.8 });
    // Out of range: the latitude clamped, the longitude wrapped (180 → −180).
    assert.deepEqual(mars("{\"mars\":{\"id\":\"\",\"lat\":95,\"lon\":180}}"), { id: "", lat: 90, lon: -180 });
    assert.deepEqual(mars("{\"mars\":{\"id\":\"\",\"lat\":-100,\"lon\":-190}}"), { id: "", lat: -90, lon: 170 });
    // An unknown id (or another body's) keeps the coordinates as coordinates.
    assert.deepEqual(mars("{\"mars\":{\"id\":\"greatRedSpot\",\"lat\":5,\"lon\":6}}"), { id: "", lat: 5, lon: 6 });
    assert.deepEqual(mars("{\"mars\":{\"lat\":5,\"lon\":6}}"), { id: "", lat: 5, lon: 6 });
    // Several bodies, each its own; an unknown body key ignored.
    const several = "{\"mars\":{\"id\":\"galeCrater\",\"lat\":-5.4,\"lon\":137.8},\"saturn\":{\"id\":\"northPole\",\"lat\":78,\"lon\":0},\"pluto\":{\"id\":\"x\",\"lat\":1,\"lon\":1}}";
    assert.deepEqual(mars(several), { id: "galeCrater", lat: -5.4, lon: 137.8 });
    assert.deepEqual(config.settingsFromValues({ Body: "saturn", BodyPlaces: several }).bodyPlace, { id: "northPole", lat: 78, lon: 0 });
    assert.deepEqual(config.settingsFromValues({ Body: "moon", BodyPlaces: several }).bodyPlace, first("moon"), "the shown body's entry missing");
    assert.equal(config.settingsFromValues({ Body: "earth", BodyPlaces: several }).bodyPlace, null);
});

test("the Earth's place is unaffected by BodyPlaces and the body", () => {
    const earth = { PlaceChosen: true, PlaceName: "Lima", PlaceLatitude: -12.04, PlaceLongitude: -77.03 };
    const raw = "{\"mars\":{\"id\":\"olympusMons\",\"lat\":18.65,\"lon\":-133.8}}";
    const expected = config.settingsFromValues(earth).place;
    for (const body of config.CONFIG_BODIES)
        assert.deepEqual(config.settingsFromValues(Object.assign({ Body: body, BodyPlaces: raw }, earth)).place, expected, body);
    assert.deepEqual(config.settingsFromValues({ Body: "mars", BodyPlaces: raw }).place, { chosen: false, name: "", lat: 0, lon: 0 });
});

test("bodyPlacesWith round-trips and keeps the other bodies' valid entries", () => {
    let values = {};
    values.BodyPlaces = config.bodyPlacesWith(values, "mars", { id: "olympusMons", lat: 18.65, lon: -133.8 });
    assert.equal(values.BodyPlaces, "{\"mars\":{\"id\":\"olympusMons\",\"lat\":18.65,\"lon\":-133.8}}");
    values.BodyPlaces = config.bodyPlacesWith(values, "moon", { id: "", lat: 10, lon: 200 });
    assert.equal(values.BodyPlaces,
        "{\"moon\":{\"id\":\"\",\"lat\":10,\"lon\":-160},\"mars\":{\"id\":\"olympusMons\",\"lat\":18.65,\"lon\":-133.8}}",
        "BODY_IDS order, longitude wrapped");
    assert.deepEqual(config.settingsFromValues(Object.assign({ Body: "mars" }, values)).bodyPlace, { id: "olympusMons", lat: 18.65, lon: -133.8 });
    assert.deepEqual(config.settingsFromValues(Object.assign({ Body: "moon" }, values)).bodyPlace, { id: "", lat: 10, lon: -160 });
    // Replacing Mars keeps the Moon; an id of another body is stored as coordinates.
    values.BodyPlaces = config.bodyPlacesWith(values, "mars", { id: "greatRedSpot", lat: 1, lon: 2 });
    assert.deepEqual(config.settingsFromValues(Object.assign({ Body: "mars" }, values)).bodyPlace, { id: "", lat: 1, lon: 2 });
    assert.deepEqual(config.settingsFromValues(Object.assign({ Body: "moon" }, values)).bodyPlace, { id: "", lat: 10, lon: -160 });
    // Invalid and unknown stored entries are dropped.
    const dropped = config.bodyPlacesWith({ BodyPlaces: "{\"pluto\":{\"lat\":1,\"lon\":1},\"venus\":{\"lat\":\"x\",\"lon\":1},\"uranus\":{\"id\":\"equator\",\"lat\":0,\"lon\":0}}" },
        "jupiter", { id: "greatRedSpot", lat: -20, lon: -47 });
    assert.equal(dropped, "{\"jupiter\":{\"id\":\"greatRedSpot\",\"lat\":-20,\"lon\":-47},\"uranus\":{\"id\":\"equator\",\"lat\":0,\"lon\":0}}");
    for (const raw of ["", "{", "[]", null, undefined])
        assert.equal(config.bodyPlacesWith({ BodyPlaces: raw }, "venus", { id: "equator", lat: 0, lon: 0 }), "{\"venus\":{\"id\":\"equator\",\"lat\":0,\"lon\":0}}");
    assert.throws(() => config.bodyPlacesWith({}, "earth", { id: "", lat: 0, lon: 0 }), RangeError);
    assert.throws(() => config.bodyPlacesWith({}, "mars", { id: "", lat: NaN, lon: 0 }), TypeError);
    assert.throws(() => config.bodyPlacesWith({}, "mars", null), TypeError);
});
