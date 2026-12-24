// SPDX-License-Identifier: MIT
// Headless tests of the assembled WallpaperView (build/package, see tools/build.sh) under
// Mesa llvmpipe on Xvfb (tools/pacing-test.sh), with plain JavaScript objects as the
// configuration (the wallpaper passes its KConfigPropertyMap):
// - a chosen place: the default-place Loader stays inactive, the first camera is at the place;
// - no place chosen: DefaultPlace is loaded and the first camera is at its place, no flight;
// - hostile configuration values: only finite camera values and shader inputs, the view
//   renders and the scheduler keeps going; switching to them flies to finite values;
// - fine-tuning, reset to the view and Side View on the left;
// - the DetailTiles entry without a detail pack (tests/pack/tst_packwallpaper.qml has the cases with one): only
//   false is off, and a close view is given no folder, requests no tile and logs nothing;
// - hostile values assigned to the EarthView directly;
// - the Earth & Moon view: its own camera whatever the stored fine-tuning, a cut into and out of
//   it, and the live cloud map's resolution chosen by its camera (read from the cloud layer with
//   the clouds off, so no request is made);
// - the Body entry: another body over its first place without a flight, Earth & Moon acting as
//   Whole Earth with another body, a wrongly cased body acting as the Earth, and the info line
//   with the body's items instead of the Earth's;
// - the last place per body (BodyPlaces) across switches, each a cut that never holds an Earth map
//   and a body map at once, the default place resolved only for the Earth, a stored fromEarth acting
//   as fixed with the Earth, and BandAnimation reaching the view for Jupiter and Saturn only;
// - the Sun: over its single place (0, 0) in Whole Earth without a flight, a stored "sun" or
//   "fromEarth" motion acting as fixed, Earth & Moon acting as Whole Earth, and another body's
//   remembered place surviving a switch to the Sun and back;
// - the Auroras entry: only false is off, the aurora URL test input reaches the view, the shown Earth
//   with the auroras on makes exactly one request (to a closed loopback port), the entry switched off
//   and another body make none, the default is on with NOAA's URL; every aurora request of this test
//   went to 127.0.0.1.
// - the Iss and IssPath entries: only false is off; the shown Earth with the station on, its default,
//   makes exactly one request for its orbit (to a closed loopback port), the station off and another body
//   make none; the default URL is CelesTrak's; the ISS views request the orbit with Iss off, are a
//   cut away, and act as Whole Earth with another body; every such request went to 127.0.0.1.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/earthmoon.mjs" as EarthMoon
import "../../build/package/contents/ui/clouds.mjs" as Clouds
import "../../build/package/contents/ui/aurora.mjs" as Aurora
import "../../build/package/contents/ui/issorbit.mjs" as OrbitAgent

Item {
    id: root

    width: 192
    height: 108

    TestCase {
        id: testCase

        name: "WallpaperView"
        when: windowShown

        SignalSpy {
            id: flyingSpy
            signalName: "flyingChanged"
        }

        // --- Helpers ------------------------------------------------------------------

        // Clouds, the Sun's live image, the auroras and the ISS off in every configuration: no view may
        // reach the live cloud server, NASA's SDO server, NOAA's SWPC server or CelesTrak.
        function config(entries) {
            return Object.assign({ Clouds: "off", SunLiveImage: false, NightSky: false, Auroras: false, Iss: false }, entries);
        }

        function create(configuration, props) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/WallpaperView.qml"));
            compare(component.status, Component.Ready, "WallpaperView.qml failed to load: " + component.errorString());
            const wallpaper = createTemporaryObject(component, root,
                Object.assign({ width: root.width, height: root.height, configuration: configuration }, props || {}));
            verify(wallpaper, "WallpaperView could not be instantiated");
            const view = findChild(wallpaper, "earthView");
            verify(view, "EarthView 'earthView' not found");
            const scheduler = findChild(view, "redrawScheduler");
            verify(scheduler, "RedrawScheduler 'redrawScheduler' not found");
            return { wallpaper: wallpaper, view: view, scheduler: scheduler, defaultLoader: findChild(wallpaper, "defaultPlaceLoader") };
        }

        // Waits until the scene graph has drawn everything requested so far: requests one more
        // frame and waits for a swap that follows a synchronisation made after the request. The first
        // frame that draws the globe or another body compiles its shader, which can hold the render
        // thread for many seconds on a loaded host, so it is waited for as a frame in flight.
        function drainFrames(window) {
            let synced = false;
            let swapped = false;
            const onSync = () => { synced = true; };
            const onSwap = () => { if (synced) swapped = true; };
            window.afterSynchronizing.connect(onSync);
            window.frameSwapped.connect(onSwap);
            window.update();
            tryVerify(() => swapped, 30000, "the requested frame was not swapped");
            window.afterSynchronizing.disconnect(onSync);
            window.frameSwapped.disconnect(onSwap);
        }

        // Waits until the view shows the globe and has swapped every frame requested so far.
        function waitShown(r) {
            tryVerify(() => r.view.ready, 30000, "the view did not become ready");
            drainFrames(r.view.Window.window);
        }

        function allFinite(value, path) {
            if (typeof value === "number") {
                verify(isFinite(value), "non-finite number at " + path + ": " + value);
                return;
            }
            if (value && typeof value === "object") {
                for (const key in value)
                    allFinite(value[key], path + "." + key);
            }
        }

        function checkFinite(r, label) {
            allFinite(r.view.cameraParams, label + " cameraParams");
            allFinite(r.view.globeRect, label + " globeRect");
            const f = r.view.frame;
            for (const key of ["camPos", "camForward", "camRight", "camUp", "planeMap", "planePerPixel", "sunDir"]) {
                verify(f[key] !== undefined, label + ": frame." + key + " missing");
                allFinite(f[key], label + " frame." + key);
            }
            verify(isFinite(r.scheduler.intervalMs) && r.scheduler.intervalMs > 0, label + ": interval " + r.scheduler.intervalMs);
        }

        readonly property var hostile: ({
            Zoom: "abc", Pitch: NaN, Heading: Infinity, Tilt: 1e308, Fov: 0, ShiftX: -1e9, ShiftY: null, FineTuned: true,
            View: 42, SideViewLeft: "yes", PlaceChosen: true, PlaceLatitude: "north", PlaceLongitude: 1e20,
            OrbitSpeed: "fast", Motion: {}
        })

        // --- Detail tiles ---------------------------------------------------------------

        // The tests' data folders hold no detail pack (tools/scratch-env.sh).
        function test_detailTilesWithoutPack_data() {
            return [
                { tag: "default", entries: {}, expected: true },
                { tag: "true", entries: { DetailTiles: true }, expected: true },
                { tag: "false-text", entries: { DetailTiles: "false" }, expected: true },
                { tag: "zero", entries: { DetailTiles: 0 }, expected: true },
                { tag: "null", entries: { DetailTiles: null }, expected: true },
                { tag: "false", entries: { DetailTiles: false }, expected: false }
            ];
        }

        function test_detailTilesWithoutPack(data) {
            failOnWarning(/./);
            const r = create(config(Object.assign({ View: "closeUp" }, data.entries)));
            waitShown(r);
            verify(r.scheduler.targetCamera.zoom > 1.5, "a close view");
            compare(r.view.detailTiles, data.expected);
            compare(r.view.detailTileBase.toString(), "");
            r.wallpaper.configuration = config({ View: "closeUp", DetailTiles: !data.expected });
            compare(r.view.detailTiles, !data.expected, "the entry changed");
            compare(r.view.detailTileBase.toString(), "");
            wait(200);
            compare(findChild(r.view, "detailTiles").filesRequested, 0);
            verify(!r.view.detailShown);
            compare(r.view.detailWindow, Qt.vector4d(0, 0, 0, 0));
        }

        // --- Place ----------------------------------------------------------------------

        function test_chosenPlace() {
            const r = create(config({ PlaceChosen: true, PlaceName: "New York", PlaceLatitude: 40.71, PlaceLongitude: -74.01 }));
            verify(r.defaultLoader, "defaultPlaceLoader not found");
            verify(!r.defaultLoader.active, "no default place is loaded while a place is chosen");
            compare(r.defaultLoader.item, null);
            compare(r.view.cameraParams.lat, 40.71);
            compare(r.view.cameraParams.lon, -74.01);
            verify(!r.view.flying);
            compare(r.wallpaper.placeSource, "chosen");
            compare(r.wallpaper.placeName, "New York");
            waitShown(r);
            compare(r.view.flightDurationMs, 0, "no flight at start-up");
            // The pinned configuration (Auroras false) reaches the view: no request to NOAA.
            compare(r.view.auroras, false);
            compare(findChild(r.view, "auroraLayer").active, false);
        }

        function test_defaultPlace() {
            const r = create(config({}));
            verify(r.defaultLoader.active);
            compare(r.defaultLoader.status, Loader.Ready);
            const defaultPlace = r.defaultLoader.item;
            verify(defaultPlace.resolved);
            const place = defaultPlace.place;
            console.log("wallpaperview: default place " + place.name + " (" + place.lat + ", " + place.lon + "), source "
                + place.source + "; time zone \"" + defaultPlace.timeZone + "\", territory \"" + defaultPlace.territory
                + "\", locale " + Qt.locale().name);
            compare(r.view.cameraParams.lat, place.lat, "the first camera is at the default place");
            compare(r.view.cameraParams.lon, place.lon);
            compare(r.wallpaper.placeSource, place.source);
            if (defaultPlace.timeZone === "" && defaultPlace.territory === "") {
                compare(place.source, "fallback");
                compare(place.name, "Prague Castle");
                compare(place.lat, 50.09);
                compare(place.lon, 14.40);
            }
            verify(!r.view.flying, "no flight at start-up");
            waitShown(r);
            compare(r.view.flightDurationMs, 0, "no flight at start-up");

            // Choosing a place unloads the default place; unchoosing it flies back.
            r.wallpaper.configuration = config({ PlaceChosen: true, PlaceLatitude: place.lat - 40, PlaceLongitude: place.lon + 60 });
            verify(!r.defaultLoader.active);
            tryVerify(() => r.view.flying, 1000, "a place change flies");
            r.wallpaper.configuration = config({});
            verify(r.defaultLoader.active);
            tryVerify(() => !r.view.flying, 10000);
            compare(r.view.cameraParams.lat, place.lat);
            compare(r.view.cameraParams.lon, place.lon);
        }

        // --- Hostile values -------------------------------------------------------------

        function test_hostileConfiguration() {
            const r = create(config(hostile));
            checkFinite(r, "hostile at start-up");
            compare(r.view.cameraParams.zoom, 0.62, "a rejected zoom falls back to the view's");
            compare(r.view.cameraParams.tilt, 60, "tilt clamped");
            compare(r.view.cameraParams.fov, 12, "fov clamped");
            compare(r.view.cameraParams.shiftX, -1.5, "shiftX clamped");
            compare(r.wallpaper.placeSource === "chosen", false, "a place with a rejected coordinate is not chosen");
            compare(r.view.motion, "fixed");
            compare(r.view.orbitSpeed, 0.4);
            // The clamped framing puts the globe beside the frame (globeRect empty), so the
            // view renders its background only: wait for the textures and until every frame
            // requested so far is swapped. The invisible globe item schedules no frame of its own;
            // the drain asks the window for one.
            tryVerify(() => r.view.texturesReady, 30000, "the textures did not load");
            r.view.boost(0);
            drainFrames(r.view.Window.window);
            verify(r.scheduler.timerRunning, "the scheduler keeps going");
            const updates = r.scheduler.updateCount;
            r.view.boost(0);
            tryVerify(() => r.scheduler.updateCount === updates + 1, 1000, "the scheduler still updates");
            checkFinite(r, "hostile after an update");
        }

        function test_switchToHostileConfiguration() {
            const r = create(config({ View: "closeUp", PlaceChosen: true, PlaceLatitude: 10, PlaceLongitude: 20 }));
            waitShown(r);
            r.wallpaper.configuration = config(hostile);
            tryVerify(() => r.view.flying, 1000, "the camera flies to the hostile configuration's values");
            checkFinite(r, "hostile during the flight");
            tryVerify(() => !r.view.flying, 15000, "the flight settles");
            checkFinite(r, "hostile after the flight");
            verify(r.scheduler.timerRunning);
        }

        function test_hostileDirectAssignments() {
            const r = create(config({}));
            waitShown(r);
            r.view.zoom = NaN;
            r.view.fov = NaN;
            r.view.lat = NaN;
            r.view.orbitSpeed = Infinity;
            r.view.motion = "orbit";
            wait(100);
            checkFinite(r, "direct NaN");
            r.view.fov = 0;
            r.view.zoom = 0;
            r.view.shiftX = Infinity;
            wait(100);
            checkFinite(r, "direct zero");
            verify(r.scheduler.timerRunning || r.scheduler.boosting, "the scheduler keeps going");
        }

        // --- Night sky ------------------------------------------------------------------

        // NightSky reaches the view; only the boolean false switches the night sky off.
        function test_nightSkyEntry() {
            const r = create(config({ NightSky: true }));
            compare(r.view.nightSky, true);
            r.wallpaper.configuration = config({ NightSky: false });
            compare(r.view.nightSky, false);
            r.wallpaper.configuration = config({ NightSky: "no" });
            compare(r.view.nightSky, true, "a hostile value keeps the default");
            r.wallpaper.configuration = config({ NightSky: undefined });
            compare(r.view.nightSky, true, "a missing value keeps the default");
        }

        // SkyLabels reaches the view; only the boolean true switches the constellations on.
        function test_skyLabelsEntry() {
            const r = create(config({ SkyLabels: true }));
            compare(r.view.skyLabels, true);
            r.wallpaper.configuration = config({ SkyLabels: false });
            compare(r.view.skyLabels, false);
            r.wallpaper.configuration = config({ SkyLabels: "yes" });
            compare(r.view.skyLabels, false, "a hostile value keeps the default");
            r.wallpaper.configuration = config({ SkyLabels: undefined });
            compare(r.view.skyLabels, false, "a missing value keeps the default");
        }

        // --- Fine-tuning ----------------------------------------------------------------

        function test_fineTuningAndReset() {
            const r = create(config({ FineTuned: true, Zoom: 1.5 }));
            compare(r.view.cameraParams.zoom, 1.5);
            waitShown(r);
            // Reset to the view: FineTuned off; the camera flies back to the view's zoom.
            r.wallpaper.configuration = config({ FineTuned: false, Zoom: 1.5 });
            tryVerify(() => r.view.flying, 1000, "reset to the view flies");
            tryVerify(() => !r.view.flying, 10000);
            compare(r.view.cameraParams.zoom, 0.62);
            // Side View on the left.
            r.wallpaper.configuration = config({ View: "sideView", SideViewLeft: true });
            tryVerify(() => r.view.flying, 1000);
            tryVerify(() => !r.view.flying, 10000);
            compare(r.view.cameraParams.shiftX, -0.55);
            compare(r.view.cameraParams.tilt, -20);
            compare(r.view.view, "sideViewMirrored");
        }

        // --- The Earth & Moon view ------------------------------------------------------

        function sameCamera(a, b) {
            for (const key of ["lat", "lon", "zoom", "pitch", "heading", "tilt", "fov", "shiftX", "shiftY"]) {
                if (Math.abs(a[key] - b[key]) > 1e-9 * Math.max(1, Math.abs(b[key])))
                    return false;
            }
            return true;
        }

        function viewCamera(r) {
            return EarthMoon.earthMoonParams(r.scheduler.timeMs, r.view.pixelWidth, r.view.pixelHeight);
        }

        function test_earthMoonEntry_data() {
            return [
                { tag: "plain", entries: { View: "earthMoon" } },
                { tag: "fine-tuned", entries: { View: "earthMoon", FineTuned: true, Zoom: 3, Pitch: 40, Heading: 90, Tilt: -30, Fov: 60,
                    ShiftX: 1, ShiftY: -1, Motion: "orbit", OrbitSpeed: 3 } },
                { tag: "hostile", entries: Object.assign({}, hostile, { View: "earthMoon" }) }
            ];
        }

        // View earthMoon gives the view's own camera; the stored fine-tuning, place and motion do not
        // move it.
        function test_earthMoonEntry(data) {
            const r = create(config(data.entries));
            compare(r.view.view, "earthMoon");
            verify(r.view.earthMoon);
            waitShown(r);
            verify(r.scheduler.earthMoonActive);
            verify(sameCamera(r.view.cameraParams, viewCamera(r)), "the view's camera");
            checkFinite(r, data.tag);
            verify(!r.view.flying);
        }

        // A configuration change into and out of the view is a cut: no flight either way.
        function test_earthMoonConfigurationCut() {
            const r = create(config({ View: "closeUp", PlaceChosen: true, PlaceLatitude: 10, PlaceLongitude: 20 }));
            waitShown(r);
            flyingSpy.target = r.scheduler;
            flyingSpy.clear();
            const updates = r.scheduler.updateCount;
            r.wallpaper.configuration = config({ View: "earthMoon", PlaceChosen: true, PlaceLatitude: 10, PlaceLongitude: 20 });
            tryVerify(() => r.scheduler.earthMoonActive, 1000, "the view is shown");
            verify(r.scheduler.updateCount > updates);
            verify(sameCamera(r.view.cameraParams, viewCamera(r)), "the view's camera at once");
            r.wallpaper.configuration = config({ View: "closeUp", PlaceChosen: true, PlaceLatitude: 10, PlaceLongitude: 20 });
            tryVerify(() => !r.scheduler.earthMoonActive, 1000, "the view is left");
            compare(r.view.cameraParams.lat, 10, "the close-up camera at once");
            compare(r.view.cameraParams.zoom, 2.2);
            wait(500);
            compare(flyingSpy.count, 0, "no flight");
            verify(!r.view.flying);
        }

        // In the view the live cloud map's resolution follows the view's own camera (2K, as its zoom
        // is far below Clouds.CLOSE_ZOOM), not the stored fine-tuning's zoom.
        function test_earthMoonLiveCloudResolution() {
            const r = create(config({ View: "earthMoon", FineTuned: true, Zoom: 8 }));
            waitShown(r);
            const layer = findChild(r.view, "cloudLayer");
            verify(r.view.cameraParams.zoom < Clouds.CLOSE_ZOOM, "the view's zoom " + r.view.cameraParams.zoom);
            compare(Clouds.liveResolutionForZoom(r.view.cameraParams.zoom), Clouds.liveResolutionForZoom(Clouds.CLOSE_ZOOM / 2));
            compare(layer.liveUrl, Clouds.liveImageUrl(Clouds.LIVE_BASE_URL, Clouds.liveResolutionForZoom(r.view.cameraParams.zoom)));
            verify(Clouds.liveResolutionForZoom(8) !== Clouds.liveResolutionForZoom(r.view.cameraParams.zoom), "a close-up would differ");
            // The same stored zoom outside the view selects the close map.
            r.wallpaper.configuration = config({ View: "closeUp", FineTuned: true, Zoom: 8 });
            tryVerify(() => layer.liveUrl === Clouds.liveImageUrl(Clouds.LIVE_BASE_URL, Clouds.liveResolutionForZoom(8)), 2000);
        }

        // --- Body -----------------------------------------------------------------------------

        // Another body is shown once its maps are loaded (the shipped maps).
        function waitBodyShown(r) {
            tryVerify(() => r.view.ready, 30000, "the body did not become ready");
            drainFrames(r.view.Window.window);
        }

        // Body mars: the view draws Mars over its first place (bodylook.mjs: Valles Marineris), not
        // over the chosen place, and the first camera is there without a flight.
        function test_bodyEntry() {
            const r = create(config({ Body: "mars", PlaceChosen: true, PlaceName: "Oslo", PlaceLatitude: 59.91, PlaceLongitude: 10.75 }));
            compare(r.view.body, "mars");
            compare(r.view.effectiveBody, "mars");
            compare(r.view.cameraParams.lat, -13.9);
            compare(r.view.cameraParams.lon, -59.2);
            verify(!r.view.flying);
            waitBodyShown(r);
            compare(r.view.shownBody, "mars");
            verify(findChild(r.view, "bodyEffect").visible);
            verify(!findChild(r.view, "earthEffect").visible);
            compare(r.view.flightDurationMs, 0, "no flight at start-up");
            checkFinite(r, "mars");
        }

        // With another body a stored Earth & Moon view acts as Whole Earth: no Earth & Moon camera, no
        // view's Moon and no Moon map of that view.
        function test_bodyEarthMoonView() {
            const r = create(config({ Body: "moon", View: "earthMoon" }));
            compare(r.view.view, "wholeEarth");
            verify(!r.view.earthMoon);
            waitBodyShown(r);
            verify(!r.scheduler.earthMoonActive);
            compare(r.view.cameraParams.zoom, 0.62, "the Whole Earth zoom");
            const viewMoon = findChild(r.view, "viewMoon"), viewMoonImage = findChild(r.view, "viewMoonImage");
            verify(!viewMoon.visible, "no Earth & Moon Moon");
            compare(String(viewMoonImage.source), "");
            compare(viewMoonImage.status, Image.Null);
        }

        // Body names are case-sensitive: "Venus" is not a body and shows the Earth.
        function test_bodyWrongCase() {
            const r = create(config({ Body: "Venus" }));
            compare(r.view.body, "earth");
            waitShown(r);
            verify(findChild(r.view, "earthEffect").visible);
            compare(String(findChild(r.view, "bodyMapImage").source), "");
        }

        // The info line with another body at a pinned clock: the body's name, the date and time, where
        // the Sun is overhead on it and its distance; not the place. The Moon at a lunar-eclipse
        // instant ends with the notice; Venus at inferior conjunction as seen from the Earth (the
        // motion passed through WallpaperView and EarthView.effectiveMotion) with the night-side note.
        function test_bodyInfoLine_data() {
            return [
                { tag: "jupiter", body: "jupiter", clock: Date.UTC(2026, 0, 15, 12, 0), name: "Jupiter",
                    last: "AU from the Earth" },
                { tag: "moon-lunar-eclipse", body: "moon", clock: Date.UTC(2026, 2, 3, 11, 33), name: "Moon",
                    last: "Lunar eclipse in progress" },
                { tag: "venus-inferior-conjunction", body: "venus", motion: "fromEarth", clock: Date.UTC(2026, 9, 24, 14, 0),
                    name: "Venus", last: "we see its night side (" + Number(0.6).toLocaleString(Qt.locale(), 'f', 1) + " % lit)" }
            ];
        }

        function test_bodyInfoLine(data) {
            const entries = { Body: data.body, InfoLine: true, PlaceChosen: true, PlaceName: "Oslo", PlaceLatitude: 59.91,
                PlaceLongitude: 10.75 };
            if (data.motion !== undefined)
                entries.Motion = data.motion;
            const r = create(config(entries));
            r.view.clockStart = data.clock;
            if (data.motion !== undefined)
                compare(r.view.effectiveMotion, data.motion);
            waitBodyShown(r);
            const line = findChild(r.wallpaper, "infoLine");
            verify(line, "the info line is loaded");
            tryVerify(() => r.view.minuteMs === data.clock, 5000, "the pinned minute is shown");
            tryVerify(() => line.text !== "", 5000, "the info line has a text");
            verify(line.text.indexOf(data.name + "  ·  " + Qt.locale().toString(new Date(data.clock), Locale.ShortFormat)) === 0,
                "starts with the body's name and the date: " + line.text);
            verify(line.text.indexOf("  ·  Sun overhead at ") > 0, line.text);
            verify(line.text.endsWith(data.last), line.text);
            verify(line.text.indexOf("Oslo") < 0);
        }

        // The last place per body across switches (each a cut, never an Earth map and a body map held
        // at once), the Earth's own place kept in its entries, and the default place resolved only
        // while the Earth is shown without a chosen place.
        function test_lastPlacePerBody() {
            const lima = { PlaceChosen: true, PlaceName: "Lima", PlaceLatitude: -12.05, PlaceLongitude: -77.04 };
            const places = '{"mars":{"id":"olympusMons","lat":18.65,"lon":-133.8}}';
            const r = create(config(lima));
            waitShown(r);
            flyingSpy.target = r.scheduler;
            flyingSpy.clear();
            // Every map image's source changes: no event with an Earth map and a body map both held.
            const earthNames = ["dayMapImage", "nightMapImage", "normalSpecularImage", "cloudMapImageA", "cloudMapImageB"];
            const bodyNames = ["bodyMapImage", "ringMapImage"];
            const holds = name => String(findChild(r.view, name).source) !== "";
            let both = 0;
            const handlers = [];
            for (const name of earthNames.concat(bodyNames)) {
                const image = findChild(r.view, name);
                const onSource = () => {
                    if (earthNames.some(holds) && bodyNames.some(holds))
                        both += 1;
                };
                image.sourceChanged.connect(onSource);
                handlers.push({ image: image, onSource: onSource });
            }
            const steps = [
                { entries: Object.assign({ Body: "mars", BodyPlaces: places }, lima), body: "mars", lat: 18.65, lon: -133.8 },
                { entries: Object.assign({ Body: "earth", BodyPlaces: places }, lima), body: "earth", lat: -12.05, lon: -77.04 },
                { entries: Object.assign({ Body: "mars", BodyPlaces: places }, lima), body: "mars", lat: 18.65, lon: -133.8 },
                { entries: { Body: "saturn", BodyPlaces: places, PlaceChosen: false }, body: "saturn", lat: -25, lon: 0 },
                { entries: { Body: "earth", BodyPlaces: places, PlaceChosen: false }, body: "earth", lat: null, lon: null }
            ];
            for (const step of steps) {
                r.wallpaper.configuration = config(step.entries);
                compare(r.defaultLoader.active, step.lat === null, step.body + ": the default place loader");
                tryVerify(() => r.view.ready && r.view.shownBody === step.body && !r.view.bodySwitchPending, 30000, step.body + " is shown");
                const lat = step.lat === null ? r.wallpaper.defaultPlace.lat : step.lat;
                const lon = step.lat === null ? r.wallpaper.defaultPlace.lon : step.lon;
                compare(r.view.lat, lat, step.body + ": the place's latitude");
                compare(r.view.lon, lon, step.body + ": the place's longitude");
                tryVerify(() => r.view.cameraParams.lat === lat, 5000, step.body + ": the camera's latitude " + r.view.cameraParams.lat);
                compare(r.view.cameraParams.lon, lon, step.body + ": the camera's longitude");
                compare(flyingSpy.count, 0, step.body + ": a cut, no flight");
                verify(!r.view.flying);
            }
            for (const h of handlers)
                h.image.sourceChanged.disconnect(h.onSource);
            compare(both, 0, "an Earth map and a body map held a source at once");
        }

        // --- The Sun -----------------------------------------------------------------------------

        function waitSunShown(r) {
            tryVerify(() => r.view.ready && r.view.shownBody === "sun", 30000, "the Sun did not become ready");
            drainFrames(r.view.Window.window);
        }

        // Body sun: the view draws the Sun over its single place (0, 0) in Whole Earth, without a
        // flight, whatever the Earth's chosen place; no default place is resolved.
        function test_sunEntry() {
            const r = create(config({ Body: "sun", PlaceChosen: true, PlaceName: "Oslo", PlaceLatitude: 59.91, PlaceLongitude: 10.75 }));
            compare(r.view.body, "sun");
            compare(r.view.effectiveBody, "sun");
            compare(r.view.view, "wholeEarth");
            compare(r.view.cameraParams.lat, 0);
            compare(r.view.cameraParams.lon, 0);
            compare(r.view.cameraParams.zoom, 0.62, "the Whole Earth zoom");
            verify(!r.view.flying);
            verify(!r.defaultLoader.active, "no default place with the Sun");
            waitSunShown(r);
            verify(findChild(r.view, "sunEffect").visible);
            verify(!findChild(r.view, "earthEffect").visible && !findChild(r.view, "bodyEffect").visible);
            compare(r.view.flightDurationMs, 0, "no flight at start-up");
            checkFinite(r, "sun");
        }

        // A stored motion that does not apply to the Sun acts as fixed: the camera stands at (0, 0).
        function test_sunStoredMotion_data() {
            return [{ tag: "sun", motion: "sun" }, { tag: "fromEarth", motion: "fromEarth" }];
        }

        function test_sunStoredMotion(data) {
            const r = create(config({ Body: "sun", Motion: data.motion }));
            compare(r.view.motion, "fixed");
            compare(r.scheduler.effectiveMotion, "fixed");
            waitSunShown(r);
            compare(r.view.effectiveMotion, "fixed");
            compare(r.view.cameraParams.lat, 0);
            compare(r.view.cameraParams.lon, 0);
        }

        // With the Sun a stored Earth & Moon view acts as Whole Earth: no Earth & Moon camera, no view's
        // Moon and no Moon map of that view.
        function test_sunEarthMoonView() {
            const r = create(config({ Body: "sun", View: "earthMoon" }));
            compare(r.view.view, "wholeEarth");
            verify(!r.view.earthMoon);
            waitSunShown(r);
            verify(!r.scheduler.earthMoonActive);
            compare(r.view.cameraParams.zoom, 0.62, "the Whole Earth zoom");
            verify(!findChild(r.view, "viewMoon").visible, "no Earth & Moon Moon");
            compare(String(findChild(r.view, "viewMoonImage").source), "");
        }

        // The Sun's live image: the entries reach the EarthView (an invalid interval acts as 30 minutes),
        // the image URL test input too; here it points at a closed loopback port, so the request is
        // refused and the procedural Sun is shown. The info line follows the view's live-image state.
        function test_sunLiveImageEntries_data() {
            return [{ tag: "180", interval: 180, expected: 180 }, { tag: "45", interval: 45, expected: 30 },
                { tag: "missing", interval: undefined, expected: 30 }];
        }

        function test_sunLiveImageEntries(data) {
            const entries = { Body: "sun", SunLiveImage: true, InfoLine: true };
            if (data.interval !== undefined)
                entries.SunCheckInterval = data.interval;
            const r = create(config(entries), { sunImageUrl: "http://127.0.0.1:9/no-sdo" });
            verify(r.view.sunLiveImage);
            compare(r.view.sunCheckIntervalMin, data.expected);
            compare(r.view.sunImageUrl, "http://127.0.0.1:9/no-sdo");
            waitSunShown(r);
            tryVerify(() => findChild(r.wallpaper, "infoLine") !== null, 5000, "the info line is loaded");
            const line = findChild(r.wallpaper, "infoLine");
            verify(!r.view.sunLiveImageShown, "nothing from a closed port");
            compare(line.sunLiveImageShown, r.view.sunLiveImageShown);
            verify(line.text.indexOf("Sun  ·  ") === 0, line.text);
            r.wallpaper.configuration = config(Object.assign({}, entries, { SunLiveImage: false }));
            verify(!r.view.sunLiveImage, "the switch reaches the view");
        }

        // The default configuration: the live image on, every 30 minutes, NASA's URL.
        function test_sunLiveImageDefaults() {
            const r = create({ Clouds: "off", NightSky: false, Auroras: false, Iss: false, Body: "earth" });
            verify(r.view.sunLiveImage, "on by default");
            compare(r.view.sunCheckIntervalMin, 30);
            compare(r.view.sunImageUrl, "https://sdo.gsfc.nasa.gov/assets/img/latest/latest_1024_HMIIC.jpg");
        }

        // Qt 6.12 logs this once for every WorkerScript it creates; a view showing the Earth with the
        // auroras on creates the aurora layer's worker (AuroraLayer.qml).
        function expectAuroraWorker() {
            ignoreWarning("QObject::connect(QJSEngine, QtObject): invalid nullptr parameter");
        }

        // The Auroras entry reaches the EarthView (only false is off), and so does the aurora URL test
        // input; here it points at a closed loopback port (one per row, so that each row's URL has no
        // earlier failure), so the request is refused and no grid is shown. With the auroras on, the
        // shown Earth makes exactly one request; the entry switched off reaches the view.
        function test_aurorasEntries_data() {
            return [{ tag: "true", value: true, expected: true }, { tag: "missing", value: undefined, expected: true },
                { tag: "string false", value: "false", expected: true }, { tag: "false", value: false, expected: false }];
        }

        function test_aurorasEntries(data) {
            const url = "http://127.0.0.1:9/no-noaa-" + data.tag.replace(" ", "-");
            const entries = {};
            if (data.value !== undefined)
                entries.Auroras = data.value;
            const configuration = config(entries);
            if (data.value === undefined)
                delete configuration.Auroras;
            if (data.expected)
                expectAuroraWorker();
            const r = create(configuration, { auroraUrl: url });
            compare(r.view.auroras, data.expected);
            compare(r.view.auroraUrl, url);
            const layer = findChild(r.view, "auroraLayer");
            const requests = () => Aurora.sharedAgent.requestLog.filter((e) => e.url === url).length;
            waitShown(r);
            if (data.expected) {
                tryVerify(() => layer.active, 10000, "the aurora layer takes part in the checks");
                tryVerify(() => requests() >= 1, 5000, "the forecast is requested");
                wait(500);
                compare(requests(), 1, "exactly one request");
                verify(!r.view.auroraGridShown, "nothing from a closed port");
                r.wallpaper.configuration = config({});
                verify(!r.view.auroras, "the switch reaches the view");
                tryVerify(() => !layer.active, 5000, "the aurora layer leaves the checks");
            } else {
                wait(500);
                verify(!layer.active);
                compare(requests(), 0, "no request with the auroras off");
            }
        }

        // Another body with the auroras on: no aurora request.
        function test_aurorasOtherBody() {
            const url = "http://127.0.0.1:9/no-noaa-mars";
            const r = create(config({ Body: "mars", Auroras: true }), { auroraUrl: url });
            verify(r.view.auroras, "the entry is read whatever the body");
            waitBodyShown(r);
            wait(500);
            verify(!findChild(r.view, "auroraLayer").active, "the aurora layer takes no part with Mars");
            compare(Aurora.sharedAgent.requestLog.filter((e) => e.url === url).length, 0, "no request with Mars");
        }

        // The default configuration: the auroras on. The default URL is NOAA's (read with the auroras
        // pinned off, so that no request is made).
        function test_aurorasDefaults() {
            expectAuroraWorker();
            const r = create({ Clouds: "off", NightSky: false }, { auroraUrl: "http://127.0.0.1:9/no-noaa-defaults",
                issUrl: "http://127.0.0.1:9/no-celestrak" });
            verify(r.view.auroras, "on by default");
            const pinned = create(config({}));
            compare(pinned.view.auroraUrl, Aurora.OVATION_URL);
            compare(pinned.view.auroraUrl, "https://services.swpc.noaa.gov/json/ovation_aurora_latest.json");
        }

        // The Iss entry reaches the EarthView (only false is off), and so does the orbit's URL test input;
        // here it points at a closed loopback port (one per row, so that each row's URL has no earlier
        // failure), so the request is refused and nothing is drawn. With the station on, the shown Earth
        // makes exactly one request; the entry switched off reaches the view.
        function test_issEntries_data() {
            return [{ tag: "true", value: true, expected: true }, { tag: "missing", value: undefined, expected: true },
                { tag: "string true", value: "true", expected: true }, { tag: "string false", value: "false", expected: true },
                { tag: "false", value: false, expected: false }];
        }

        function issRequests(url) {
            return OrbitAgent.sharedAgent.requestLog.filter((e) => e.url === url).length;
        }

        function test_issEntries(data) {
            const url = "http://127.0.0.1:9/no-celestrak-" + data.tag.replace(" ", "-");
            const configuration = config({ Iss: data.value });
            if (data.value === undefined)
                delete configuration.Iss;
            const r = create(configuration, { issUrl: url });
            compare(r.view.iss, data.expected);
            compare(r.view.issUrl, url);
            compare(r.view.issView, "");
            waitShown(r);
            if (data.expected) {
                tryVerify(() => issRequests(url) >= 1, 5000, "the orbit is requested");
                wait(500);
                compare(issRequests(url), 1, "exactly one request");
                compare(r.view.issElements, null, "nothing from a closed port");
                r.wallpaper.configuration = config({ Iss: false });
                verify(!r.view.iss, "the switch reaches the view");
            } else {
                wait(500);
                compare(issRequests(url), 0, "no request with the station off");
            }
            compare(findChild(r.view, "issLayer"), null, "no marker without an orbit");
        }

        // The IssPath entry reaches the EarthView (only false is off), whatever Iss says.
        function test_issPathEntry_data() {
            return [{ tag: "true", value: true, expected: true }, { tag: "missing", value: undefined, expected: true },
                { tag: "string false", value: "false", expected: true }, { tag: "false", value: false, expected: false }];
        }

        function test_issPathEntry(data) {
            const r = create(config(data.value === undefined ? {} : { IssPath: data.value }));
            compare(r.view.issPath, data.expected);
            verify(!r.view.iss, "the path's entry leaves the station's");
            r.wallpaper.configuration = config({ IssPath: !data.expected });
            compare(r.view.issPath, !data.expected, "a change reaches the view");
        }

        // The default configuration: the station and its path on, exactly one request for the orbit once
        // shown and no marker without an orbit. The default URL is CelesTrak's (read with the station pinned
        // off, so that no request is made).
        function test_issDefaults() {
            const url = "http://127.0.0.1:9/no-celestrak-defaults";
            const r = create({ Clouds: "off", SunLiveImage: false, NightSky: false, Auroras: false }, { issUrl: url });
            verify(r.view.iss, "the station on by default");
            verify(r.view.issPath, "the path on by default");
            waitShown(r);
            tryVerify(() => issRequests(url) >= 1, 5000, "the orbit is requested");
            wait(500);
            compare(issRequests(url), 1, "exactly one request");
            compare(findChild(r.view, "issLayer"), null, "no marker without an orbit");
            const pinned = create(config({}));
            verify(!pinned.view.iss);
            compare(pinned.view.issUrl, "https://celestrak.org/NORAD/elements/gp.php?CATNR=25544&FORMAT=CSV");
        }

        // The ISS views with Iss off: the view needs the orbit, so it makes one request, and selecting it
        // from Whole Earth is a cut. After the refused request the view flies the fallback orbit.
        function test_issViewEntries_data() {
            return [{ tag: "issChase" }, { tag: "issAbove" }];
        }

        function test_issViewEntries(data) {
            const url = "http://127.0.0.1:9/no-celestrak-" + data.tag;
            const r = create(config({}), { issUrl: url });
            waitShown(r);
            compare(issRequests(url), 0, "none in Whole Earth");
            flyingSpy.target = r.scheduler;
            flyingSpy.clear();
            r.wallpaper.configuration = config({ View: data.tag });
            compare(r.view.issView, data.tag);
            verify(!r.view.iss);
            tryVerify(() => r.view.shownIssView === data.tag, 10000, "the view is drawn");
            wait(500);
            compare(issRequests(url), 1, "exactly one request");
            verify(!r.view.issLive, "the fallback orbit after the refusal");
            compare(flyingSpy.count, 0, "a cut, no flight");
        }

        // A stored ISS view and the station on with Mars: Mars in Whole Globe, no request.
        function test_issOtherBody_data() {
            return [{ tag: "issChase" }, { tag: "issAbove" }];
        }

        function test_issOtherBody(data) {
            const url = "http://127.0.0.1:9/no-celestrak-mars-" + data.tag;
            const r = create(config({ Body: "mars", View: data.tag, Iss: true }), { issUrl: url });
            verify(r.view.iss, "the entry is read whatever the body");
            compare(r.view.view, "wholeEarth");
            compare(r.view.issView, "");
            waitBodyShown(r);
            wait(500);
            compare(issRequests(url), 0, "no request with Mars");
        }

        // Mars over a remembered place → the Sun → Mars: Mars's place returns, each switch a cut.
        function test_sunKeepsTheBodyPlaces() {
            const places = '{"mars":{"id":"olympusMons","lat":18.65,"lon":-133.8}}';
            const r = create(config({ Body: "mars", BodyPlaces: places }));
            waitBodyShown(r);
            compare(r.view.cameraParams.lat, 18.65);
            flyingSpy.target = r.scheduler;
            flyingSpy.clear();
            r.wallpaper.configuration = config({ Body: "sun", BodyPlaces: places });
            tryVerify(() => r.view.ready && r.view.shownBody === "sun" && !r.view.bodySwitchPending, 30000, "the Sun is shown");
            compare(r.view.cameraParams.lat, 0);
            compare(r.view.cameraParams.lon, 0);
            r.wallpaper.configuration = config({ Body: "mars", BodyPlaces: places });
            tryVerify(() => r.view.ready && r.view.shownBody === "mars" && !r.view.bodySwitchPending, 30000, "Mars is shown");
            compare(r.view.cameraParams.lat, 18.65);
            compare(r.view.cameraParams.lon, -133.8);
            compare(flyingSpy.count, 0, "cuts, no flight");
        }

        // A stored fromEarth with the Earth acts as fixed: the camera stands at the place.
        function test_fromEarthWithTheEarth() {
            const r = create(config({ Motion: "fromEarth", PlaceChosen: true, PlaceLatitude: 59.91, PlaceLongitude: 10.75 }));
            compare(r.view.motion, "fixed");
            compare(r.scheduler.effectiveMotion, "fixed");
            waitShown(r);
            compare(r.view.cameraParams.lat, 59.91);
            compare(r.view.cameraParams.lon, 10.75);
        }

        // BandAnimation reaches the view for Jupiter and Saturn only.
        function test_bandAnimationEntry_data() {
            return [{ tag: "mars", body: "mars", expected: false }, { tag: "jupiter", body: "jupiter", expected: true },
                { tag: "saturn", body: "saturn", expected: true }, { tag: "earth", body: "earth", expected: false }];
        }

        function test_bandAnimationEntry(data) {
            const r = create(config({ Body: data.body, BandAnimation: true }));
            compare(r.view.bandAnimation, data.expected);
            const off = create(config({ Body: data.body, BandAnimation: false }));
            compare(off.view.bandAnimation, false);
        }

        // No view of this test made a live-cloud request, and every request for the auroras and the ISS's
        // orbit went to 127.0.0.1.
        function cleanupTestCase() {
            compare(JSON.stringify(Clouds.sharedHub.requestLog), "[]", "live-cloud requests were made");
            for (const e of Aurora.sharedAgent.requestLog)
                verify(e.url.indexOf("http://127.0.0.1") === 0, "an aurora request left the loopback interface: " + JSON.stringify(e));
            for (const e of OrbitAgent.sharedAgent.requestLog)
                verify(e.url.indexOf("http://127.0.0.1") === 0, "a request for the ISS's orbit left the loopback interface: " + JSON.stringify(e));
        }
    }
}
