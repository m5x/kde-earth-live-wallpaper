// SPDX-License-Identifier: MIT
// Headless pacing tests of the Sun shown instead of the Earth (EarthView.body "sun",
// shaders/sun.frag) under Mesa llvmpipe on Xvfb (tools/pacing-test.sh, which writes the map sets
// build/pacing/fixtures/set-<n>/; this file runs in its own process, so each set's maps are cold in
// Qt's pixmap cache when a case here first loads them):
// - the rate, measured as tests/pacing/tst_pacing.qml measures it: Whole Earth and Close-up at a
//   simulated 3840×2160 and 2160×3840 in "fixed", the time warp making the computed interval with
//   the granulation's term (pacing.mjs sunGranulationPxPerSec) 100 ms, and once in "orbit"; the
//   frame count over 2 s in the band of tst_pacing.qml;
// - no floor: a frozen clock redraws every maxIntervalMs, the granulation adds nothing;
// - the granulation's phase from the scheduler's instant (bodylook.mjs sunPhase) in every update;
// - zero updates and frames while paused, the phase standing still; one update and one frame on
//   resume, at the resume instant;
// - the switch: Earth → Sun → Earth and Saturn → Sun → Mars, each a cut; to the Sun the frame
//   without a globe and then exactly one update (no map loads); the old maps released before the
//   frame without a globe and the new ones requested after it; only the shown body's maps held;
//   nothing afterwards; a switch while paused does nothing until the resume;
// - the night sky with the Sun: always "day", the Milky Way map never requested and the sky's term
//   never in the interval, also with the camera over the Earth's night side;
// - a picture of the disc (EarthView.sunImage, the fixtures build/pacing/fixtures/sun-picture-<n>.png,
//   as the live image is shown): the Sun stands still, redrawn at the maximum interval instead of the
//   granulation's; one update and one frame per new picture and none between; a new picture while
//   paused draws nothing until the resume, which draws it with one update; zero updates and frames
//   while paused; the pictures held only while the Sun is shown.
// The night sky, the clouds, the eclipse and the info line are off unless a case turns them on.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/pacing.mjs" as Pacing
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/bodylook.mjs" as BodyLook
import "../../build/package/contents/ui/astronomy.mjs" as Astronomy
import "../../build/package/contents/ui/sky.mjs" as Sky

Item {
    id: root

    width: 192
    height: 108

    TestCase {
        id: testCase

        name: "SunPacing"
        when: windowShown

        readonly property real t0: Date.UTC(2026, 2, 20, 12, 0, 0)
        // Real observation period and target interval of the rate cases, milliseconds; the band of
        // their frame counts as in tests/pacing/tst_pacing.qml.
        readonly property int period: 2000
        readonly property real targetInterval: 100
        readonly property real bandLow: 0.2
        readonly property real bandHigh: 0.1

        // Frames swapped, counted by a Connections connected before any view's.
        property int framesSeen: 0
        // The switch timeline: the window's synchronised and swapped frames through a Connections
        // connected before the view's own, so they are delivered in the same order.
        property var timeline: null

        SignalSpy {
            id: flyingSpy
            signalName: "flyingChanged"
        }

        Connections {
            id: frameWatch
            target: null
            function onFrameSwapped() {
                testCase.framesSeen += 1;
            }
        }

        Connections {
            id: timelineWatch
            target: null
            function onAfterSynchronizing() {
                if (testCase.timeline)
                    testCase.timeline.push({ kind: "sync" });
            }
            function onFrameSwapped() {
                if (testCase.timeline)
                    testCase.timeline.push({ kind: "swap" });
            }
        }

        // --- Helpers ------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/pacing/fixtures/" + name).toString();
        }

        // The inputs of a map set: the Earth's maps, the bundled cloud map and the body maps.
        function mapSet(n) {
            const dir = "set-" + n + "/";
            return {
                dayMap: fixture(dir + "grey.png"),
                nightMap: fixture(dir + "night-black.png"),
                normalSpecularMap: fixture(dir + "flat.png"),
                bundledCloudMap: fixture(dir + "clouds.png"),
                bodyMapBase: fixture(dir + "planets/")
            };
        }

        // An EarthView showing the Sun with the clock standing still at t0, the clouds, the night sky
        // and the eclipse off: { view, scheduler, window }.
        function create(props) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const view = createTemporaryObject(component, root, Object.assign({
                width: root.width, height: root.height, body: "sun", motion: "fixed", lat: 0, lon: 0, timeScale: 0,
                clockStart: testCase.t0, cloudMode: "off", nightSky: false, solarEclipse: false
            }, props));
            verify(view, "EarthView could not be instantiated");
            const scheduler = findChild(view, "redrawScheduler");
            verify(scheduler);
            return { view: view, scheduler: scheduler, window: view.Window.window, sun: findChild(view, "sunEffect") };
        }

        function waitReady(r, body) {
            tryVerify(() => r.view.ready && r.view.shownBody === body && !r.view.bodySwitchPending, 15000,
                "the view did not show " + body);
        }

        // Requests one frame and waits until a frame synchronised after the request has been swapped
        // (tests/pacing/tst_maxquality.qml): every frame requested before is then delivered.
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

        readonly property var mapImages: ["dayMapImage", "nightMapImage", "normalSpecularImage", "coarseReliefImage", "cloudMapImageA", "cloudMapImageB",
            "bodyMapImage", "ringMapImage", "sunImageA", "sunImageB"]

        function held(r) {
            return mapImages.filter(name => findChild(r.view, name).source.toString() !== "");
        }

        function inBand(count, expected) {
            return count >= expected * (1 - bandLow) - 1 && count <= expected * (1 + bandHigh) + 1;
        }

        // The Sun's rule (pacing.mjs redrawIntervalMs with the granulation's term) for a view, motion
        // and simulated size at timeScale.
        function sunRule(viewId, motion, w, h, timeScale, maxIntervalMs) {
            const v = Camera.VIEWS[viewId];
            const size = { zoom: v.zoom * BodyLook.fit("sun"), pitch: v.pitch, pixelWidth: w, pixelHeight: h };
            return Pacing.redrawIntervalMs(Object.assign({ motion: motion, speed: Pacing.DEFAULT_ORBIT_SPEED, maxFps: Pacing.DEFAULT_MAX_FPS,
                maxIntervalMs: maxIntervalMs === undefined ? Pacing.DEFAULT_MAX_INTERVAL_MS : maxIntervalMs, timeScale: timeScale,
                body: "sun", featurePxPerSec: Pacing.sunGranulationPxPerSec(size) }, size));
        }

        // --- Rates ------------------------------------------------------------------------

        function test_rate_data() {
            const rows = [];
            for (const viewId of ["wholeEarth", "closeUp"]) {
                for (const size of [[3840, 2160], [2160, 3840]])
                    rows.push({ tag: viewId + "-fixed-" + size[0] + "x" + size[1], view: viewId, motion: "fixed", w: size[0], h: size[1] });
            }
            rows.push({ tag: "wholeEarth-orbit-3840x2160", view: "wholeEarth", motion: "orbit", w: 3840, h: 2160 });
            return rows;
        }

        // The time warp makes the computed interval 100 ms; the frame count over 2 s lies in the band
        // of tests/pacing/tst_pacing.qml.
        function test_rate(data) {
            const timeScale = sunRule(data.view, data.motion, data.w, data.h, 1) / targetInterval;
            compare(Math.round(sunRule(data.view, data.motion, data.w, data.h, timeScale)), targetInterval);
            const r = create({ view: data.view, motion: data.motion, timeScale: timeScale, pixelWidth: data.w, pixelHeight: data.h });
            frameWatch.target = r.window;
            waitReady(r, "sun");
            drainFrames(r.window);
            const expected = sunRule(data.view, data.motion, data.w, data.h, timeScale);
            verify(Math.abs(r.scheduler.intervalMs - expected) < 1e-6 * expected, "interval " + r.scheduler.intervalMs + ", rule " + expected);
            framesSeen = 0;
            const updates = r.scheduler.updateCount;
            wait(period);
            const count = framesSeen;
            const expectedCount = period / expected;
            console.log("sun: rate " + data.tag + ": " + count + " frames and " + (r.scheduler.updateCount - updates) + " updates in "
                + period + " ms, expected " + expectedCount.toFixed(1) + " (interval " + expected.toFixed(1) + " ms, time scale "
                + timeScale.toFixed(2) + ", " + Pacing.framesPerMinute(sunRule(data.view, data.motion, data.w, data.h, 1)).toFixed(2)
                + " frames per minute at real time)");
            verify(inBand(count, expectedCount), data.tag + ": " + count + " frames, expected " + expectedCount);
            frameWatch.target = null;
        }

        // A frozen clock: one update per maxIntervalMs, the granulation adds nothing.
        function test_noFloor() {
            const r = create({ view: "closeUp", timeScale: 0, maxIntervalMs: 300, pixelWidth: 3840, pixelHeight: 2160 });
            frameWatch.target = r.window;
            waitReady(r, "sun");
            drainFrames(r.window);
            compare(r.scheduler.intervalMs, 300, "the max interval");
            compare(sunRule("closeUp", "fixed", 3840, 2160, 0, 300), 300);
            framesSeen = 0;
            wait(period);
            console.log("sun: frozen clock: " + framesSeen + " frames in " + period + " ms");
            verify(inBand(framesSeen, period / 300), framesSeen + " frames, expected " + (period / 300));
            frameWatch.target = null;
        }

        // --- The phase ----------------------------------------------------------------------

        // After each of three updates at a running clock the phase is the scheduler's instant's, and
        // it changes from update to update.
        function test_phaseFromTheInstant() {
            const r = create({ view: "closeUp", timeScale: sunRule("closeUp", "fixed", 3840, 2160, 1) / 200, pixelWidth: 3840,
                pixelHeight: 2160 });
            waitReady(r, "sun");
            const phases = [];
            const onUpdate = () => phases.push({ phase: r.sun.phase, timeMs: r.scheduler.timeMs });
            r.scheduler.frameRequested.connect(onUpdate);
            tryVerify(() => phases.length >= 3, 5000, "three updates");
            r.scheduler.frameRequested.disconnect(onUpdate);
            for (let i = 0; i < 3; ++i) {
                compare(phases[i].phase, BodyLook.sunPhase(phases[i].timeMs), "update " + i);
                if (i > 0)
                    verify(phases[i].phase !== phases[i - 1].phase, "the phase moves between updates");
            }
            compare(r.sun.hasImage, 0);
            verify(r.scheduler.sunGranulation, "the granulation's term is on with the procedural disc");
        }

        // --- Pause ----------------------------------------------------------------------------

        // Paused: no update, no frame, the phase still; on resume exactly one update and one frame,
        // showing the resume instant.
        function test_paused() {
            const r = create({ view: "wholeEarth", timeScale: 1, clockStart: NaN });
            frameWatch.target = r.window;
            waitReady(r, "sun");
            drainFrames(r.window);
            r.view.pauseRequested = true;
            verify(r.view.paused);
            drainFrames(r.window);
            wait(300);
            const updates = r.scheduler.updateCount;
            const phase = r.sun.phase;
            framesSeen = 0;
            wait(period);
            compare(r.scheduler.updateCount, updates, "no update while paused");
            compare(framesSeen, 0, "no frame while paused");
            compare(r.sun.phase, phase, "the phase stands still while paused");
            verify(!r.scheduler.timerRunning);
            const before = Date.now();
            r.view.pauseRequested = false;
            wait(1500);
            compare(r.scheduler.updateCount, updates + 1, "exactly one update on resume");
            compare(framesSeen, 1, "exactly one frame on resume");
            verify(r.scheduler.timeMs >= before, "the resume instant is shown");
            compare(r.sun.phase, BodyLook.sunPhase(r.scheduler.timeMs));
            frameWatch.target = null;
        }

        // --- The switch -------------------------------------------------------------------------

        function test_switch_data() {
            return [
                { tag: "earth-sun-earth", start: "earth", steps: ["sun", "earth"], set: 0 },
                { tag: "saturn-sun-mars", start: "saturn", steps: ["sun", "mars"], set: 1 }
            ];
        }

        // Each step a cut; to the Sun the frame without a globe and then exactly one update; old maps
        // released before that frame and new ones requested after it; only the shown body's maps held;
        // nothing afterwards with the clock standing still.
        function test_switch(data) {
            const r = create(Object.assign({ body: data.start }, mapSet(data.set)));
            waitReady(r, data.start);
            drainFrames(r.window);
            flyingSpy.target = r.scheduler;
            frameWatch.target = r.window;
            for (const body of data.steps) {
                flyingSpy.clear();
                const updates = r.scheduler.updateCount;
                const oldHeld = held(r);
                // The timeline of the map sources and the window's frames.
                const log = [];
                const handlers = [];
                timeline = log;
                timelineWatch.target = r.window;
                for (const name of mapImages) {
                    const image = findChild(r.view, name);
                    const onSource = () => log.push({ kind: "source", name: name, has: image.source.toString() !== "" });
                    image.sourceChanged.connect(onSource);
                    handlers.push({ image: image, onSource: onSource });
                }
                framesSeen = 0;
                r.view.body = body;
                waitReady(r, body);
                const delta = r.scheduler.updateCount - updates;
                wait(200);
                const frames = framesSeen;
                drainFrames(r.window);
                timelineWatch.target = null;
                timeline = null;
                for (const h of handlers)
                    h.image.sourceChanged.disconnect(h.onSource);
                console.log("sun: switch " + data.tag + " to " + body + ": " + delta + " updates, " + frames + " frames; "
                    + log.map(e => e.kind === "source" ? e.name + (e.has ? "+" : "-") : e.kind).join(" "));
                compare(flyingSpy.count, 0, body + ": a cut, no flight");
                verify(!r.view.flying);
                if (body === "sun") {
                    compare(delta, 2, "the frame without a globe and exactly one update for the Sun");
                    verify(frames >= 2 && frames <= delta + 1, frames + " frames for " + delta + " updates");
                    compare(held(r).length, 0, "no map with the Sun");
                    verify(r.sun.visible);
                    verify(!findChild(r.view, "earthEffect").visible && !findChild(r.view, "bodyEffect").visible);
                    compare(findChild(r.view, "cloudLayer").effectiveMode, "off");
                } else {
                    verify(held(r).length > 0, body + ": its maps are held");
                    verify(!r.sun.visible);
                    compare(held(r).indexOf("sunImageA"), -1);
                    compare(held(r).indexOf("sunImageB"), -1);
                }
                // Release before load: the last old source cleared, then a synchronised and swapped
                // frame, then the first new source set.
                let lastClear = -1, firstSet = -1;
                for (let i = 0; i < log.length; ++i) {
                    if (log[i].kind === "source" && !log[i].has)
                        lastClear = i;
                    if (log[i].kind === "source" && log[i].has && firstSet < 0)
                        firstSet = i;
                }
                if (oldHeld.length > 0)
                    verify(lastClear >= 0 && (firstSet < 0 || lastClear < firstSet), "every old source cleared before a new one is set");
                const syncAfter = log.findIndex((e, i) => i > lastClear && e.kind === "sync");
                const swapAfter = log.findIndex((e, i) => i > syncAfter && syncAfter >= 0 && e.kind === "swap");
                verify(syncAfter >= 0 && swapAfter > syncAfter, "a frame without a globe was synchronised and swapped");
                if (firstSet >= 0)
                    verify(swapAfter < firstSet, "the new maps were requested after the frame without a globe");
                // Nothing afterwards with the clock standing still.
                const after = r.scheduler.updateCount;
                framesSeen = 0;
                wait(1000);
                compare(r.scheduler.updateCount, after, body + ": no update afterwards");
                compare(framesSeen, 0, body + ": no frame afterwards");
            }
            frameWatch.target = null;
        }

        // A switch to the Sun while paused: no update, no frame, the sources unchanged; the resume
        // makes the switch.
        function test_pausedSwitch() {
            const r = create(Object.assign({ body: "earth" }, mapSet(2)));
            frameWatch.target = r.window;
            waitReady(r, "earth");
            drainFrames(r.window);
            r.view.pauseRequested = true;
            verify(r.view.paused);
            wait(300);
            const updates = r.scheduler.updateCount;
            const sources = held(r).join(",");
            framesSeen = 0;
            r.view.body = "sun";
            wait(1000);
            compare(r.scheduler.updateCount, updates, "no update while paused");
            compare(framesSeen, 0, "no frame while paused");
            compare(held(r).join(","), sources, "the sources unchanged");
            compare(r.view.shownBody, "earth");
            r.view.pauseRequested = false;
            waitReady(r, "sun");
            compare(held(r).length, 0);
            frameWatch.target = null;
        }

        // --- The night sky ---------------------------------------------------------------------------

        // The night sky on with the camera in orbit over the side away from the Earth's sub-solar point
        // (dark for the Earth there): with the Sun always "day", the Milky Way map is never requested
        // and the interval is the one without the sky.
        function test_nightSky() {
            const sub = Astronomy.subsolarOfDate(t0);
            const lon = Astronomy.wrap180(sub.lon + 180);
            verify(Sky.exposureAt(-sub.lat, lon, t0).dark > 0.99, "the Earth's night side");
            const timeScale = 0.5;
            const r = create({ nightSky: true, motion: "orbit", lat: -sub.lat, lon: lon, timeScale: timeScale, pixelWidth: 3840,
                pixelHeight: 2160 });
            waitReady(r, "sun");
            tryVerify(() => findChild(r.view, "nightSky") !== null && findChild(r.view, "nightSky").ready, 15000, "the night sky is drawn");
            const sky = findChild(r.view, "nightSky");
            verify(sky.alwaysDay);
            compare(sky.skyExposure.dark, 0);
            wait(500);
            compare(String(findChild(r.view, "milkyWayImage").source), "", "the Milky Way map is never requested");
            verify(!findChild(r.view, "milkyWay").requested);
            const expected = sunRule("wholeEarth", "orbit", 3840, 2160, timeScale);
            verify(Math.abs(r.scheduler.intervalMs - expected) < 1e-6 * expected, "interval " + r.scheduler.intervalMs
                + ", without the sky " + expected);
            // The Earth there would take the sky's term (shorter).
            const camera = Object.assign({ lat: -sub.lat, lon: lon }, Camera.VIEWS.wholeEarth);
            const earthWithSky = Pacing.redrawIntervalWithSkyMs({ motion: "orbit", speed: Pacing.DEFAULT_ORBIT_SPEED, camera: camera,
                pixelWidth: 3840, pixelHeight: 2160, maxFps: Pacing.DEFAULT_MAX_FPS, maxIntervalMs: Pacing.DEFAULT_MAX_INTERVAL_MS,
                timeScale: timeScale, dark: 1 });
            console.log("sun: night sky on, orbit: interval " + r.scheduler.intervalMs.toFixed(1) + " ms (the Earth's with the sky "
                + earthWithSky.toFixed(1) + " ms)");
            verify(earthWithSky < expected, "the sky's term would be shorter");
        }

        // --- The picture of the disc ---------------------------------------------------------------

        // With a picture the Sun stands still: in "fixed" at a time warp that makes the granulation's
        // interval 100 ms, the interval is the maximum interval (300 ms) and the frame count over 2 s is
        // in its band; without the picture the granulation's 100 ms return.
        function test_stillWithPicture() {
            const timeScale = sunRule("closeUp", "fixed", 3840, 2160, 1) / targetInterval;
            const withGranulation = sunRule("closeUp", "fixed", 3840, 2160, timeScale, 300);
            compare(Math.round(withGranulation), targetInterval);
            const r = create({ view: "closeUp", timeScale: timeScale, maxIntervalMs: 300, pixelWidth: 3840, pixelHeight: 2160,
                sunImage: fixture("sun-picture-0.png") });
            frameWatch.target = r.window;
            waitReady(r, "sun");
            tryVerify(() => r.sun.hasImage === 1, 5000, "the picture is drawn");
            drainFrames(r.window);
            compare(r.scheduler.intervalMs, 300, "the maximum interval");
            verify(!r.scheduler.sunGranulation, "no granulation term with the picture");
            framesSeen = 0;
            wait(period);
            const still = framesSeen;
            verify(inBand(still, period / 300), still + " frames, expected " + period / 300);

            r.view.sunImage = "";
            tryVerify(() => r.sun.hasImage === 0 && r.scheduler.sunGranulation, 5000, "the procedural disc returns");
            drainFrames(r.window);
            verify(Math.abs(r.scheduler.intervalMs - withGranulation) < 1e-6 * withGranulation, "interval " + r.scheduler.intervalMs);
            framesSeen = 0;
            wait(period);
            console.log("sun: picture: " + still + " frames in " + period + " ms with the picture, " + framesSeen + " without");
            verify(inBand(framesSeen, period / withGranulation), framesSeen + " frames, expected " + period / withGranulation);
            frameWatch.target = null;
        }

        // A frozen clock: a new picture gives exactly one update and one frame, then nothing; a new
        // picture while paused draws nothing until the resume, which draws it with one update and one
        // frame.
        function test_oneRedrawPerNewPicture() {
            const r = create({ view: "wholeEarth", timeScale: 0, maxIntervalMs: 600000, sunImage: fixture("sun-picture-1.png") });
            frameWatch.target = r.window;
            waitReady(r, "sun");
            tryVerify(() => r.sun.hasImage === 1, 5000, "the first picture is drawn");
            drainFrames(r.window);
            wait(300);
            const first = r.sun.sunImage.source.toString();
            let updates = r.scheduler.updateCount;
            framesSeen = 0;
            r.view.sunImage = fixture("sun-picture-2.png");
            tryVerify(() => r.sun.sunImage.source.toString() === fixture("sun-picture-2.png"), 5000, "the second picture is drawn");
            wait(500);
            compare(r.scheduler.updateCount, updates + 1, "one update for the new picture");
            compare(framesSeen, 1, "one frame for the new picture");
            compare(findChild(r.view, "sunImageLayer").back.status, Image.Null, "the first picture is released");
            verify(first !== r.sun.sunImage.source.toString());
            updates = r.scheduler.updateCount;
            framesSeen = 0;
            wait(1000);
            compare(r.scheduler.updateCount, updates, "no update between pictures");
            compare(framesSeen, 0, "no frame between pictures");

            r.view.pauseRequested = true;
            verify(r.view.paused);
            wait(300);
            drainFrames(r.window);
            updates = r.scheduler.updateCount;
            framesSeen = 0;
            r.view.sunImage = fixture("sun-picture-3.png");
            wait(1500);
            compare(r.scheduler.updateCount, updates, "no update while paused");
            compare(framesSeen, 0, "no frame while paused");
            compare(r.sun.sunImage.source.toString(), fixture("sun-picture-2.png"), "the shown picture is kept while paused");
            r.view.pauseRequested = false;
            wait(1500);
            compare(r.scheduler.updateCount, updates + 1, "one update on resume");
            compare(framesSeen, 1, "one frame on resume");
            compare(r.sun.sunImage.source.toString(), fixture("sun-picture-3.png"), "the resume draws the new picture");
            frameWatch.target = null;
        }

        // With the picture shown and the view paused: zero updates and frames.
        function test_pausedWithPicture() {
            const r = create({ view: "wholeEarth", timeScale: 1, clockStart: NaN, maxIntervalMs: 300, sunImage: fixture("sun-picture-4.png") });
            frameWatch.target = r.window;
            waitReady(r, "sun");
            tryVerify(() => r.sun.hasImage === 1, 5000, "the picture is drawn");
            r.view.pauseRequested = true;
            verify(r.view.paused);
            wait(300);
            drainFrames(r.window);
            const updates = r.scheduler.updateCount;
            framesSeen = 0;
            wait(period);
            compare(r.scheduler.updateCount, updates, "no update while paused");
            compare(framesSeen, 0, "no frame while paused");
            frameWatch.target = null;
        }

        // The pictures are held only while the Sun is shown: the Earth releases them, the Sun loads the
        // picture again.
        function test_pictureOnlyWithTheSun() {
            const r = create(Object.assign({ view: "wholeEarth", sunImage: fixture("sun-picture-5.png") }, mapSet(3)));
            waitReady(r, "sun");
            tryVerify(() => r.sun.hasImage === 1, 5000, "the picture is drawn");
            r.view.body = "earth";
            waitReady(r, "earth");
            tryVerify(() => findChild(r.view, "sunImageA").status === Image.Null && findChild(r.view, "sunImageB").status === Image.Null,
                5000, "both pictures released");
            compare(r.view.sunImageDisc.radius, 0);
            r.view.body = "sun";
            waitReady(r, "sun");
            tryVerify(() => r.sun.hasImage === 1 && r.view.sunImageDisc.plausible, 5000, "the picture is loaded again");
        }
    }
}
