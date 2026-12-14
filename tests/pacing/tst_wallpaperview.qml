// SPDX-License-Identifier: MIT
// Headless tests of the assembled WallpaperView (build/package, see tools/build.sh) under
// Mesa llvmpipe on Xvfb (tools/pacing-test.sh), with plain JavaScript objects as the
// configuration (the wallpaper passes its KConfigPropertyMap):
// - a chosen place: the default-place Loader stays inactive, the first camera is at the place;
// - no place chosen: DefaultPlace is loaded and the first camera is at its place, no flight;
// - hostile configuration values: only finite camera values and shader inputs, the view
//   renders and the scheduler keeps going; switching to them flies to finite values;
// - fine-tuning, reset to the view and Side View on the left;
// - hostile values assigned to the EarthView directly;
// - the Earth & Moon view: its own camera whatever the stored fine-tuning, a cut into and out of
//   it, and the live cloud map's resolution chosen by its camera (read from the cloud layer with
//   the clouds off, so no request is made);
// - the Body entry: another body over its first place without a flight, Earth & Moon acting as
//   Whole Earth with another body, a wrongly cased body acting as the Earth, and the info line
//   without the Earth's items.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/earthmoon.mjs" as EarthMoon
import "../../build/package/contents/ui/clouds.mjs" as Clouds

Item {
    id: root

    width: 192
    height: 108

    TestCase {
        id: testCase

        name: "WallpaperView"
        when: windowShown

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        SignalSpy {
            id: flyingSpy
            signalName: "flyingChanged"
        }

        // --- Helpers ------------------------------------------------------------------

        // Clouds off in every configuration: no view may reach a live-cloud server.
        function config(entries) {
            return Object.assign({ Clouds: "off", NightSky: false }, entries);
        }

        function create(configuration) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/WallpaperView.qml"));
            compare(component.status, Component.Ready, "WallpaperView.qml failed to load: " + component.errorString());
            const wallpaper = createTemporaryObject(component, root,
                { width: root.width, height: root.height, configuration: configuration });
            verify(wallpaper, "WallpaperView could not be instantiated");
            const view = findChild(wallpaper, "earthView");
            verify(view, "EarthView 'earthView' not found");
            const scheduler = findChild(view, "redrawScheduler");
            verify(scheduler, "RedrawScheduler 'redrawScheduler' not found");
            return { wallpaper: wallpaper, view: view, scheduler: scheduler, defaultLoader: findChild(wallpaper, "defaultPlaceLoader") };
        }

        function waitShown(r) {
            frameSpy.target = r.view.Window.window;
            tryVerify(() => r.view.ready, 30000, "the view did not become ready");
            frameSpy.clear();
            findChild(r.view, "earthEffect").update();
            frameSpy.wait(10000);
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
            // view renders its background only: wait for the textures and one rendered frame.
            // The invisible globe item schedules no frame of its own, so the window is asked
            // to render one.
            frameSpy.target = r.view.Window.window;
            tryVerify(() => r.view.texturesReady, 30000, "the textures did not load");
            frameSpy.clear();
            r.view.boost(0);
            r.view.Window.window.update();
            frameSpy.wait(10000);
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
            frameSpy.target = r.view.Window.window;
            tryVerify(() => r.view.ready, 30000, "the body did not become ready");
            frameSpy.clear();
            findChild(r.view, "bodyEffect").update();
            frameSpy.wait(10000);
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

        // The info line with another body: the date and time, none of the Earth's items.
        function test_bodyInfoLine() {
            const r = create(config({ Body: "jupiter", InfoLine: true, PlaceChosen: true, PlaceName: "Oslo", PlaceLatitude: 59.91,
                PlaceLongitude: 10.75 }));
            waitBodyShown(r);
            const line = findChild(r.wallpaper, "infoLine");
            verify(line, "the info line is loaded");
            tryVerify(() => line.text !== "", 5000, "the info line has a text");
            compare(line.text, Qt.locale().toString(new Date(r.view.minuteMs), Locale.ShortFormat), "the date and time only");
            verify(line.text.indexOf("Sun overhead") < 0);
            verify(line.text.indexOf("Oslo") < 0);
        }

        // No view of this test made a live-cloud request.
        function cleanupTestCase() {
            compare(JSON.stringify(Clouds.sharedHub.requestLog), "[]", "live-cloud requests were made");
        }
    }
}
