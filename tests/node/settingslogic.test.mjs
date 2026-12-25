// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/settingslogic.mjs, the write rules of the settings page: view
// selection, fine-tuning (the first move copies the view's values), clamping, reset, the
// logarithmic zoom and speed sliders, the place writes and the coordinate validation. Each write
// is also applied to the values and read back through config.mjs settingsFromValues, so the page
// and the wallpaper agree. Expected camera values come from camera.mjs VIEWS.
import { test } from "node:test";
import assert from "node:assert/strict";

import * as logic from "../../package/contents/ui/settingslogic.mjs";
import { settingsFromValues, RANGES, CONFIG_BODIES, CONFIG_VIEWS } from "../../package/contents/ui/config.mjs";
import { VIEWS } from "../../package/contents/ui/camera.mjs";
import { QUICK_PLACES } from "../../package/contents/ui/place.mjs";

const KEYS = ["zoom", "pitch", "heading", "tilt", "fov", "shiftX", "shiftY"];

function cameraOf(viewId) {
    return Object.fromEntries(KEYS.map((k) => [k, VIEWS[viewId][k]]));
}

function close(a, b, eps = 1e-9) {
    return Math.abs(a - b) <= eps;
}

test("selecting a view writes the view, the side and FineTuned false; the runtime shows that view", () => {
    const tuned = { View: "closeUp", FineTuned: true, Zoom: 3 };
    const left = logic.selectView(tuned, "sideView", true);
    assert.deepEqual(left, { View: "sideView", SideViewLeft: true, FineTuned: false });
    assert.equal(settingsFromValues(logic.applyWrites(tuned, left)).viewId, "sideViewMirrored");
    assert.deepEqual(settingsFromValues(logic.applyWrites(tuned, left)).camera, cameraOf("sideViewMirrored"));
    const horizon = logic.selectView({ SideViewLeft: true }, "horizon");
    assert.deepEqual(horizon, { View: "horizon", FineTuned: false });
    assert.deepEqual(settingsFromValues(logic.applyWrites({ SideViewLeft: true }, horizon)).camera, cameraOf("horizon"));
});

test("the first fine-tune copies the view's seven values with the moved one replaced", () => {
    const values = { View: "closeUp" };
    const writes = logic.fineTune(values, "zoom", 3);
    const c = VIEWS.closeUp;
    assert.deepEqual(writes, { Zoom: 3, Pitch: c.pitch, Heading: c.heading, Tilt: c.tilt, Fov: c.fov, ShiftX: c.shiftX,
        ShiftY: c.shiftY, FineTuned: true });
    const after = settingsFromValues(logic.applyWrites(values, writes));
    assert.equal(after.fineTuned, true);
    assert.deepEqual(after.camera, Object.assign(cameraOf("closeUp"), { zoom: 3 }), "only the zoom changed for the runtime");
});

test("a second fine-tune writes only that parameter", () => {
    const values = logic.applyWrites({ View: "closeUp" }, logic.fineTune({ View: "closeUp" }, "zoom", 3));
    assert.deepEqual(logic.fineTune(values, "pitch", 40), { Pitch: 40 });
    const after = settingsFromValues(logic.applyWrites(values, { Pitch: 40 }));
    assert.equal(after.camera.zoom, 3);
    assert.equal(after.camera.pitch, 40);
});

test("fine-tune values are clamped to the ranges; unknown parameters and non-numbers write nothing", () => {
    const tuned = { FineTuned: true };
    for (const key of KEYS) {
        const entry = key === "fov" ? "Fov" : key.charAt(0).toUpperCase() + key.slice(1);
        assert.deepEqual(logic.fineTune(tuned, key, 1e9), { [entry]: RANGES[key][1] }, key + " high");
        assert.deepEqual(logic.fineTune(tuned, key, -1e9), { [entry]: RANGES[key][0] }, key + " low");
    }
    assert.deepEqual(logic.fineTune(tuned, "lat", 3), {});
    assert.deepEqual(logic.fineTune(tuned, "zoom", NaN), {});
    assert.deepEqual(logic.fineTune(tuned, "zoom", "abc"), {});
});

test("in the Earth & Moon view a fine-tune writes nothing", () => {
    for (const values of [{ View: "earthMoon" }, { View: "earthMoon", FineTuned: true, Zoom: 2 }]) {
        for (const key of KEYS)
            assert.deepEqual(logic.fineTune(values, key, 1), {}, key);
    }
    assert.deepEqual(logic.selectView({ View: "closeUp", FineTuned: true }, "earthMoon"), { View: "earthMoon", FineTuned: false });
});

test("in the ISS views a fine-tune writes nothing", () => {
    for (const view of ["issChase", "issAbove"]) {
        for (const values of [{ View: view }, { View: view, FineTuned: true, Zoom: 2 }, { Body: "earth", View: view, Iss: false }]) {
            for (const key of KEYS)
                assert.deepEqual(logic.fineTune(values, key, 1), {}, view + " " + key);
        }
        assert.deepEqual(logic.selectView({ View: "closeUp", FineTuned: true }, view), { View: view, FineTuned: false });
    }
});

test("the views offered, fine-tuning and the motion controls per body and view", () => {
    const own = ["issChase", "issAbove", "earthMoon"];
    assert.deepEqual(logic.viewsShown({}), CONFIG_VIEWS);
    for (const body of CONFIG_BODIES) {
        const earth = body === "earth";
        for (const view of CONFIG_VIEWS) {
            const values = { Body: body, View: view };
            const label = body + " " + view;
            const iss = view === "issChase" || view === "issAbove";
            assert.deepEqual(logic.viewsShown(values), earth ? CONFIG_VIEWS : ["wholeEarth", "closeUp", "horizon", "sideView", "farOut"], label);
            assert.equal(logic.issViewShown(values), earth && iss, label);
            assert.equal(logic.fineTuningApplies(values), !(earth && own.includes(view)), label);
            assert.equal(logic.motionApplies(values), !(earth && iss), label);
        }
    }
    for (const values of [{}, null, { View: "IssChase" }, { View: 3 }]) {
        assert.equal(logic.issViewShown(values), false, JSON.stringify(values));
        assert.equal(logic.fineTuningApplies(values), true, JSON.stringify(values));
        assert.equal(logic.motionApplies(values), true, JSON.stringify(values));
    }
});

test("reset to the view writes FineTuned false and the runtime shows the view's values again", () => {
    const values = { View: "horizon", FineTuned: true, Zoom: 1, Pitch: 10 };
    assert.deepEqual(logic.resetToView(), { FineTuned: false });
    assert.deepEqual(settingsFromValues(logic.applyWrites(values, logic.resetToView())).camera, cameraOf("horizon"));
    assert.deepEqual(logic.effectiveCamera(values), Object.assign(cameraOf("horizon"), { zoom: 1, pitch: 10 }));
});

test("logarithmic zoom slider: ends, round trip, clamping", () => {
    assert.ok(close(logic.zoomFromSlider(0), 0.15));
    assert.ok(close(logic.zoomFromSlider(1), 8));
    assert.ok(close(logic.zoomFromSlider(-1), 0.15));
    assert.ok(close(logic.zoomFromSlider(2), 8));
    for (const zoom of [0.15, 0.3, 0.62, 1.25, 2.2, 4.2, 8])
        assert.ok(close(logic.zoomFromSlider(logic.sliderFromZoom(zoom)), zoom, 1e-9), String(zoom));
    assert.equal(logic.sliderFromZoom(100), 1);
    assert.equal(logic.sliderFromZoom(0.01), 0);
    assert.ok(close(logic.sliderFromZoom(Math.sqrt(0.15 * 8)), 0.5), "the geometric middle is the slider's middle");
});

test("orbit speed slider: logarithmic over 0.02 … 3, the sign from the direction, round trip", () => {
    assert.deepEqual(logic.SPEED_RANGE, [0.02, 3]);
    assert.ok(close(logic.speedFromSlider(0, true), 0.02));
    assert.ok(close(logic.speedFromSlider(1, true), 3));
    assert.ok(close(logic.speedFromSlider(1, false), -3));
    for (const speed of [0.02, 0.4, 1, 3, -0.4, -3]) {
        const back = logic.speedFromSlider(logic.sliderFromSpeed(speed), logic.isEastward(speed));
        assert.ok(close(back, speed, 1e-9), speed + " → " + back);
        assert.equal(settingsFromValues({ OrbitSpeed: back }).orbitSpeed, back, "within the runtime's range");
    }
    assert.equal(logic.sliderFromSpeed(0), 0, "a still orbit shows the slider's start");
    assert.equal(logic.sliderFromSpeed(10), 1);
    assert.equal(logic.isEastward(0), true);
    assert.equal(logic.isEastward(-0.1), false);
    assert.ok(close(logic.minutesPerOrbit(0.4), 15), "0.4°/s is 15 minutes per orbit");
    assert.ok(close(logic.minutesPerOrbit(-3), 2));
    assert.equal(logic.minutesPerOrbit(0), Infinity);
});

test("city and quick-place writes choose the place with name and coordinates", () => {
    const prague = { name: "Prague", country: "CZ", lat: 50.09, lon: 14.42, population: 1 };
    const city = logic.chooseCity(prague);
    assert.deepEqual(city, { PlaceChosen: true, PlaceName: "Prague", PlaceLatitude: 50.09, PlaceLongitude: 14.42 });
    const place = settingsFromValues(city).place;
    assert.equal(place.chosen, true);
    assert.equal(place.name, "Prague");
    assert.equal(place.lat, 50.09);
    assert.ok(close(place.lon, 14.42, 1e-9), "longitude " + place.lon);
    const south = QUICK_PLACES.find((p) => p.id === "southPole");
    assert.deepEqual(logic.chooseQuickPlace(south, "Südpol"),
        { PlaceChosen: true, PlaceName: "Südpol", PlaceLatitude: -80, PlaceLongitude: 0 });
    assert.deepEqual(logic.useDefaultPlace(), { PlaceChosen: false });
    assert.equal(settingsFromValues(logic.applyWrites(city, logic.useDefaultPlace())).place.chosen, false);
});

test("coordinate validation: the ends are valid, beyond them and non-numbers are invalid with the field flagged", () => {
    for (const [lat, lon] of [[90, 180], [-90, -180], [0, 0], [-33.87, 151.21]])
        assert.deepEqual(logic.validateCoordinates(lat, lon), { ok: true, latError: false, lonError: false }, lat + "," + lon);
    assert.deepEqual(logic.validateCoordinates(90.01, 0), { ok: false, latError: true, lonError: false });
    assert.deepEqual(logic.validateCoordinates(0, -180.5), { ok: false, latError: false, lonError: true });
    assert.deepEqual(logic.validateCoordinates(NaN, 0), { ok: false, latError: true, lonError: false });
    assert.deepEqual(logic.validateCoordinates(0, Infinity), { ok: false, latError: false, lonError: true });
    assert.deepEqual(logic.validateCoordinates("", ""), { ok: false, latError: true, lonError: true }, "empty");
    assert.deepEqual(logic.validateCoordinates(undefined, null), { ok: false, latError: true, lonError: true });
    assert.deepEqual(logic.useCoordinates(-33.87, 151.21, "33.87° S, 151.21° E"),
        { PlaceChosen: true, PlaceName: "33.87° S, 151.21° E", PlaceLatitude: -33.87, PlaceLongitude: 151.21 });
    assert.deepEqual(logic.useCoordinates(91, 0, "x"), {});
});

test("night sky switch: on unless NightSky is false, as the wallpaper reads it", () => {
    const on = [{}, { NightSky: true }, { NightSky: null }, { NightSky: "no" }, { NightSky: 0 },
        { NightSky: "" }, { NightSky: NaN }, { NightSky: undefined }, { NightSky: "false" }];
    for (const values of on) {
        assert.equal(logic.nightSkyOn(values), true, JSON.stringify(values));
        assert.equal(logic.nightSkyOn(values), settingsFromValues(values).nightSky);
    }
    assert.equal(logic.nightSkyOn({ NightSky: false }), false);
    assert.equal(logic.nightSkyOn({ NightSky: false, SkyLabels: true }), false);
});

test("constellations switch: on only for SkyLabels true, as the wallpaper reads it", () => {
    for (const values of [{ SkyLabels: true }, { SkyLabels: true, NightSky: false }])
        assert.equal(logic.skyLabelsOn(values), true, JSON.stringify(values));
    for (const values of [{}, { SkyLabels: "true" }, { SkyLabels: 1 }, { SkyLabels: null },
        { SkyLabels: false }, { SkyLabels: NaN }, { SkyLabels: "" }]) {
        assert.equal(logic.skyLabelsOn(values), false, JSON.stringify(values));
        assert.equal(logic.skyLabelsOn(values), settingsFromValues(values).skyLabels);
    }
});

test("constellations switch is available exactly while the night sky is on", () => {
    const rows = [{}, { NightSky: true }, { NightSky: null }, { NightSky: "no" }, { NightSky: 0 },
        { NightSky: "" }, { NightSky: NaN }, { NightSky: false }, { NightSky: false, SkyLabels: true },
        { NightSky: true, SkyLabels: true }, { SkyLabels: true }];
    for (const values of rows)
        assert.equal(logic.skyLabelsAvailable(values), logic.nightSkyOn(values), JSON.stringify(values));
    assert.equal(logic.skyLabelsAvailable({ NightSky: false, SkyLabels: true }), false);
    assert.equal(logic.skyLabelsAvailable({ SkyLabels: false }), true);
});

test("the display helpers leave their input unchanged", () => {
    for (const fn of [logic.nightSkyOn, logic.skyLabelsOn, logic.skyLabelsAvailable]) {
        const values = { NightSky: false, SkyLabels: true, View: "horizon" };
        const before = structuredClone(values);
        fn(values);
        assert.deepEqual(values, before, fn.name);
    }
});

// --- Body -------------------------------------------------------------------------------------

const BODIES = ["earth", "moon", "mercury", "venus", "mars", "jupiter", "saturn", "uranus", "neptune", "sun"];
const EARTH_PLACE = { PlaceChosen: true, PlaceName: "Lima", PlaceLatitude: -12.05, PlaceLongitude: -77.04 };

test("selecting a body writes Body only; unknown or wrongly cased ids write nothing", () => {
    for (const id of BODIES) {
        assert.deepEqual(logic.selectBody(id), { Body: id });
        assert.equal(logic.shownBody(logic.applyWrites(EARTH_PLACE, logic.selectBody(id))), id);
    }
    for (const bad of ["Mars", "Sun", "SUN", "", null, undefined, 3])
        assert.deepEqual(logic.selectBody(bad), {}, String(bad));
    assert.equal(logic.shownBody({ Body: "pluto" }), "earth", "an unknown stored body shows the Earth");
    assert.equal(logic.earthShown({}), true);
    assert.equal(logic.earthShown({ Body: "moon" }), false);
});

test("the motions shown: fromEarth only for another body; a stored fromEarth acts as fixed with the Earth", () => {
    assert.deepEqual(logic.motionsShown({}), ["orbit", "fixed", "sun"]);
    for (const id of BODIES.slice(1, -1))
        assert.deepEqual(logic.motionsShown({ Body: id }), ["orbit", "fixed", "sun", "fromEarth"], id);
    assert.equal(logic.effectiveMotion({ Motion: "fromEarth" }), "fixed");
    assert.equal(logic.effectiveMotion({ Body: "mars", Motion: "fromEarth" }), "fromEarth");
});

test("the Sun's sections: fixed and orbit only, no places, clouds and band animation off", () => {
    const sun = { Body: "sun" };
    assert.equal(logic.sunShown(sun), true);
    assert.equal(logic.earthShown(sun), false);
    assert.deepEqual(logic.motionsShown(sun), ["orbit", "fixed"]);
    for (const motion of ["sun", "fromEarth"])
        assert.equal(logic.effectiveMotion({ Body: "sun", Motion: motion }), "fixed", motion);
    assert.equal(logic.effectiveMotion({ Body: "sun", Motion: "orbit" }), "orbit");
    assert.equal(logic.placesApply(sun), false);
    assert.deepEqual(logic.bodyPlaceOf(sun), { id: "", lat: 0, lon: 0 });
    assert.deepEqual(logic.chooseBodyPlace(sun, "sun", "sun"), {});
    assert.deepEqual(logic.useBodyCoordinates(sun, "sun", 10, 10), {});
    assert.equal(logic.cloudsApply(sun), false);
    assert.equal(logic.bandAnimationAvailable(sun), false);
    assert.equal(logic.bandAnimationOn({ Body: "sun", BandAnimation: true }), true, "kept while hidden");
    // The other bodies are unchanged.
    for (const id of BODIES.slice(0, -1)) {
        assert.equal(logic.sunShown({ Body: id }), false, id);
        assert.equal(logic.placesApply({ Body: id }), true, id);
    }
    for (const wrong of ["Sun", "SUN"])
        assert.equal(logic.sunShown({ Body: wrong }), false, wrong);
    // Selecting the Sun writes Body only, and selecting another body afterwards returns its place.
    const mars = { Body: "mars", BodyPlaces: '{"mars":{"id":"olympusMons","lat":18.65,"lon":-133.8}}', Motion: "fromEarth" };
    const shown = logic.applyWrites(mars, logic.selectBody("sun"));
    assert.deepEqual(logic.selectBody("sun"), { Body: "sun" });
    assert.equal(shown.BodyPlaces, mars.BodyPlaces);
    assert.equal(shown.Motion, "fromEarth", "the stored motion stays");
    assert.equal(logic.effectiveMotion(shown), "fixed");
    const back = logic.applyWrites(shown, logic.selectBody("mars"));
    assert.deepEqual(logic.bodyPlaceOf(back), { id: "olympusMons", lat: 18.65, lon: -133.8 });
    assert.equal(logic.effectiveMotion(back), "fromEarth");
});

test("choosing a body place writes BodyPlaces only, keeps the other bodies and reads back", () => {
    const values = Object.assign({ Body: "mars" }, EARTH_PLACE);
    const w = logic.chooseBodyPlace(values, "mars", "olympusMons");
    assert.deepEqual(Object.keys(w), ["BodyPlaces"]);
    assert.equal(w.BodyPlaces, '{"mars":{"id":"olympusMons","lat":18.65,"lon":-133.8}}');
    const after = logic.applyWrites(values, w);
    assert.deepEqual(logic.bodyPlaceOf(after), { id: "olympusMons", lat: 18.65, lon: -133.8 });
    const saturn = logic.applyWrites(after, logic.chooseBodyPlace(after, "saturn", "northPole"));
    assert.equal(saturn.BodyPlaces,
        '{"mars":{"id":"olympusMons","lat":18.65,"lon":-133.8},"saturn":{"id":"northPole","lat":78,"lon":0}}');
    assert.deepEqual(logic.bodyPlaceOf(Object.assign({}, saturn, { Body: "saturn" })), { id: "northPole", lat: 78, lon: 0 });
    assert.deepEqual(settingsFromValues(saturn).place, settingsFromValues(EARTH_PLACE).place, "the Earth's place stays");
    for (const [body, id] of [["mars", "greatRedSpot"], ["earth", "equator"], ["pluto", "equator"], ["mars", ""]])
        assert.deepEqual(logic.chooseBodyPlace(values, body, id), {}, body + " " + id);
    assert.equal(logic.bodyPlaceOf(EARTH_PLACE), null, "no body place while the Earth is shown");
});

test("body coordinates: valid ones write BodyPlaces with id \"\", invalid ones and the Earth nothing", () => {
    const w = logic.useBodyCoordinates({ Body: "moon" }, "moon", 12.5, -170);
    assert.equal(w.BodyPlaces, '{"moon":{"id":"","lat":12.5,"lon":-170}}');
    assert.deepEqual(logic.bodyPlaceOf(Object.assign({ Body: "moon" }, w)), { id: "", lat: 12.5, lon: -170 });
    assert.equal(logic.useBodyCoordinates({}, "moon", 0, 180).BodyPlaces, '{"moon":{"id":"","lat":0,"lon":-180}}');
    for (const [lat, lon] of [[91, 0], [0, 181], [NaN, 0], [0, Infinity]])
        assert.deepEqual(logic.useBodyCoordinates({}, "moon", lat, lon), {}, lat + " " + lon);
    assert.deepEqual(logic.useBodyCoordinates({}, "earth", 1, 1), {});
});

test("band animation switch: available for Jupiter and Saturn only; shows the stored choice", () => {
    for (const id of BODIES)
        assert.equal(logic.bandAnimationAvailable({ Body: id }), id === "jupiter" || id === "saturn", id);
    assert.equal(logic.bandAnimationOn({}), false);
    assert.equal(logic.bandAnimationOn({ BandAnimation: true, Body: "mars" }), true, "kept while hidden");
    assert.equal(logic.bandAnimationOn({ BandAnimation: "true" }), false);
    assert.equal(logic.bandAnimationOn(null), false);
});

test("clouds apply to the Earth only", () => {
    for (const id of BODIES)
        assert.equal(logic.cloudsApply({ Body: id }), id === "earth", id);
    assert.equal(logic.cloudsApply({ Body: "Venus" }), true, "a wrongly cased body shows the Earth");
});

test("with another body a stored view that places its own camera fine-tunes Whole Earth", () => {
    for (const view of ["earthMoon", "issChase", "issAbove"]) {
        const values = { Body: "mars", View: view, FineTuned: true, Zoom: 2 };
        const w = logic.fineTune(values, "pitch", 10);
        assert.deepEqual(w, Object.assign({ View: "wholeEarth", FineTuned: true }, {
            Zoom: VIEWS.wholeEarth.zoom, Pitch: 10, Heading: VIEWS.wholeEarth.heading, Tilt: VIEWS.wholeEarth.tilt,
            Fov: VIEWS.wholeEarth.fov, ShiftX: VIEWS.wholeEarth.shiftX, ShiftY: VIEWS.wholeEarth.shiftY }), view);
        const after = settingsFromValues(logic.applyWrites(values, w));
        assert.equal(after.viewId, "wholeEarth", view);
        assert.equal(after.fineTuned, true, view);
        assert.equal(after.camera.pitch, 10, view);
    }
});

// --- The Sun's live image -------------------------------------------------------------------------

test("the Sun's live-image controls: shown only for the Sun; the switch and the interval follow the wallpaper's rules", () => {
    for (const id of ["earth", "moon", "mars", "jupiter", "saturn"])
        assert.equal(logic.sunLiveImageAvailable({ Body: id }), false, id);
    assert.equal(logic.sunLiveImageAvailable({}), false, "the default body is the Earth");
    assert.equal(logic.sunLiveImageAvailable({ Body: "sun" }), true);
    assert.equal(logic.sunLiveImageAvailable({ Body: "Sun" }), false, "an unknown body shows the Earth");

    assert.equal(logic.sunLiveImageOn({}), true);
    assert.equal(logic.sunLiveImageOn({ SunLiveImage: false }), false);
    assert.equal(logic.sunLiveImageOn({ SunLiveImage: "false" }), true);
    assert.equal(logic.sunLiveImageOn({ Body: "mars", SunLiveImage: false }), false, "kept while hidden");

    assert.equal(logic.sunCheckIntervalOf({}), 30);
    assert.equal(logic.sunCheckIntervalOf({ SunCheckInterval: 180 }), 180);
    assert.equal(logic.sunCheckIntervalOf({ SunCheckInterval: 45 }), 30);

    assert.deepEqual(logic.selectSunCheckInterval(30), { SunCheckInterval: 30 });
    assert.deepEqual(logic.selectSunCheckInterval(60), { SunCheckInterval: 60 });
    assert.deepEqual(logic.selectSunCheckInterval(180), { SunCheckInterval: 180 });
    for (const bad of [45, 0, "60", null, undefined, NaN])
        assert.deepEqual(logic.selectSunCheckInterval(bad), {}, String(bad));
});

// --- The auroras ----------------------------------------------------------------------------------

test("the auroras switch: shown only for the Earth; on unless exactly false, kept while hidden", () => {
    for (const id of CONFIG_BODIES)
        assert.equal(logic.aurorasAvailable({ Body: id }), id === "earth", id);
    assert.equal(logic.aurorasAvailable({}), true, "the default body is the Earth");
    assert.equal(logic.aurorasAvailable({ Body: "Mars" }), true, "a wrongly cased body shows the Earth");
    assert.equal(logic.aurorasAvailable({ Body: "earth", View: "earthMoon" }), true, "the Earth & Moon view");

    assert.equal(logic.aurorasOn({}), true);
    assert.equal(logic.aurorasOn({ Auroras: true }), true);
    assert.equal(logic.aurorasOn({ Auroras: false }), false);
    for (const kept of ["false", 0, null, "", 1])
        assert.equal(logic.aurorasOn({ Auroras: kept }), true, JSON.stringify(kept));
    assert.equal(logic.aurorasOn({ Body: "mars", Auroras: false }), false, "kept while hidden");
    assert.equal(logic.aurorasOn({ Body: "sun", Auroras: false }), false, "kept while hidden");
});

// --- The space station ------------------------------------------------------------------------------

test("the station's switches: shown only for the Earth; on unless exactly false, kept while hidden", () => {
    for (const id of CONFIG_BODIES)
        assert.equal(logic.issAvailable({ Body: id }), id === "earth", id);
    assert.equal(logic.issAvailable({}), true, "the default body is the Earth");
    for (const view of CONFIG_VIEWS)
        assert.equal(logic.issAvailable({ Body: "earth", View: view }), true, view);

    for (const [on, entry] of [[logic.issOn, "Iss"], [logic.issPathOn, "IssPath"]]) {
        assert.equal(on({}), true, entry);
        assert.equal(on({ [entry]: true }), true, entry);
        assert.equal(on({ [entry]: false }), false, entry);
        for (const kept of ["true", "false", 0, null, undefined, "", 1, {}])
            assert.equal(on({ [entry]: kept }), true, entry + " " + JSON.stringify(kept));
        for (const stored of [true, false])
            assert.equal(on({ Body: "mars", [entry]: stored }), stored, entry + " " + stored + " kept while hidden");
    }
    assert.equal(logic.issPathOn({ Iss: false }), true, "the station's switch leaves the path's choice");
    assert.equal(logic.issOn({ IssPath: false }), true, "the path's switch leaves the station's choice");
});

test("the path's switch: usable with the Earth while the station is on or an ISS view is shown", () => {
    for (const view of CONFIG_VIEWS) {
        const iss = view === "issChase" || view === "issAbove";
        assert.equal(logic.issPathAvailable({ View: view, Iss: true }), true, view);
        assert.equal(logic.issPathAvailable({ View: view, Iss: false }), iss, view + ", station off");
        for (const body of CONFIG_BODIES.filter((id) => id !== "earth")) {
            for (const on of [true, false])
                assert.equal(logic.issPathAvailable({ Body: body, View: view, Iss: on }), false, body + " " + view);
        }
    }
    assert.equal(logic.issPathAvailable({}), true, "the defaults: the station on");
});

// --- The finest live clouds -------------------------------------------------------------------------

test("the finest live clouds' switch: usable with live clouds on the Earth; on unless exactly false, kept while disabled", () => {
    for (const body of [undefined, ...CONFIG_BODIES])
        for (const [mode, live] of [["live", true], [undefined, true], ["", true], ["drift", true], ["bundled", false], ["off", false]]) {
            const values = { Body: body, Clouds: mode }, what = body + " " + mode;
            assert.equal(logic.fineCloudsAvailable(values), live && (body === undefined || body === "earth"), what);
            for (const stored of [true, false])
                assert.equal(logic.fineCloudsOn(Object.assign({ FineClouds: stored }, values)), stored, what + " " + stored);
        }
    for (const values of [{}, null, undefined]) {
        assert.equal(logic.fineCloudsAvailable(values), true, "the defaults: live clouds on the Earth");
        assert.equal(logic.fineCloudsOn(values), true);
    }
    for (const kept of ["false", 0, null, "", 1])
        assert.equal(logic.fineCloudsOn({ FineClouds: kept }), true, JSON.stringify(kept));
});

// --- The detail tiles -------------------------------------------------------------------------------

test("the detail tiles' switch: shown only for the Earth; on unless exactly false, kept while hidden", () => {
    for (const id of CONFIG_BODIES)
        assert.equal(logic.detailTilesAvailable({ Body: id }), id === "earth", id);
    assert.equal(logic.detailTilesAvailable({}), true, "the default body is the Earth");
    assert.equal(logic.detailTilesAvailable({ Body: "Mars" }), true, "a wrongly cased body shows the Earth");
    for (const view of CONFIG_VIEWS)
        assert.equal(logic.detailTilesAvailable({ Body: "earth", View: view }), true, view);

    assert.equal(logic.detailTilesOn({}), true);
    assert.equal(logic.detailTilesOn({ DetailTiles: true }), true);
    assert.equal(logic.detailTilesOn({ DetailTiles: false }), false);
    for (const kept of ["false", 0, null, "", 1])
        assert.equal(logic.detailTilesOn({ DetailTiles: kept }), true, JSON.stringify(kept));
    for (const body of ["mars", "sun"])
        for (const stored of [true, false])
            assert.equal(logic.detailTilesOn({ Body: body, DetailTiles: stored }), stored, body + " " + stored + " kept while hidden");
});
