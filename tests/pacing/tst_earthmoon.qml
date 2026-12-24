// SPDX-License-Identifier: MIT
// Headless pacing tests of the Earth & Moon view (the assembled EarthView, build/package, see
// tools/build.sh) under Mesa llvmpipe on Xvfb (tools/pacing-test.sh, which also writes the fixture
// copies of the Moon map in build/pacing/fixtures/moon-view-<n>.jpg: each case that counts the
// update of the map's readiness loads its own copy, so it is never in Qt's pixmap cache). Motion
// "fixed", clouds off, the solar eclipse off and the night sky off unless a case needs it.
// - The rate (the time warp making the computed interval 100 ms, 20 scheduler updates followed however
//   long they take: followUpdates, checkRate; frames counted with a SignalSpy on the window's
//   frameSwapped), with pixelWidth and pixelHeight simulating 3840×2160 and 2160×3840: a gibbous Moon and the greatest lunar
//   eclipse of 2025-03-14; the night sky on at a crescent in deep night (the stars' term). Each
//   update's interval is pacing.mjs earthMoonIntervalMs for the view's camera at its instant.
// - The cut (frozen clock): entering the view from Whole Earth and leaving it to Whole Earth and to
//   Close-up make one update each (and, entering, one more when the Moon map is ready), no flight
//   and the target shown; a camera entry and the view changed in one event-loop turn, in both
//   orders and directions, also.
// - The camera entries, the place and the motion do not move the view's camera: zero frames, no
//   flight. A size change re-fits it with one update and no flight.
// - Paused: zero frames, the timer stopped; a view switch while paused is a cut on resume; a Moon
//   map that becomes ready while paused draws nothing until resume. A missing map: one warning,
//   no Moon, no extra update.
// - The info line's lunar-eclipse notice through WallpaperView (configuration as in
//   tst_infoline.qml, Prague, motion "fixed", 3840×2160), in Whole Earth and in the Earth & Moon
//   view, with the clock warped across the first and the last umbral contact of 2025-03-14: the
//   notice appears at the first minute boundary at which the eclipse is in progress and disappears
//   at the first one at which it is not, and the updates per simulated minute are those of the
//   view's interval with the minute ticks.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/pacing.mjs" as Pacing
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/earthmoon.mjs" as EarthMoon
import "../../build/package/contents/ui/sky.mjs" as Sky
import "../../build/package/contents/ui/clouds.mjs" as Clouds
import "../../build/package/contents/ui/shadow.mjs" as Shadow
import "../../build/package/contents/ui/aurora.mjs" as Aurora
import "../../build/package/contents/ui/issorbit.mjs" as OrbitAgent

Item {
    id: root

    width: 192
    height: 108

    TestCase {
        id: testCase

        name: "EarthMoonPacing"
        when: windowShown

        readonly property var place: ({ lat: 50.09, lon: 14.4 })
        readonly property real gibbous: Date.parse("2026-01-29T18:00:00Z")
        // A crescent whose camera is in deep night (sky.mjs exposureAt at the camera).
        readonly property real crescent: Date.parse("2026-01-21T18:00:00Z")
        // The greatest eclipse of the total lunar eclipse of 2025-03-14 (NASA).
        readonly property real eclipse: Date.parse("2025-03-14T06:58:41.7Z")
        readonly property var landscape4k: ({ name: "3840x2160", w: 3840, h: 2160 })
        readonly property var portrait4k: ({ name: "2160x3840", w: 2160, h: 3840 })
        readonly property var warning: /^EarthView: the Moon map failed to load/
        readonly property var cameraKeys: ["lat", "lon", "zoom", "pitch", "heading", "tilt", "fov", "shiftX", "shiftY"]
        // The rate cases: the time warp makes the interval targetInterval real ms, and they follow the
        // updates the rule makes in period real ms (also the length of the zero-frame windows). bandHigh:
        // how far the updates may exceed the rule's rate over the time that passed (checkRate).
        readonly property int period: 2000
        readonly property real targetInterval: 100
        readonly property real bandHigh: 0.1
        // The next unused fixture copy of the Moon map.
        property int nextMap: 0
        // One record per scheduler update while sampling: { camera, flying, earthMoon }.
        property var samples: []

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        SignalSpy {
            id: flyingSpy
            signalName: "flyingChanged"
        }

        Connections {
            id: sampler
            target: null
            function onFrameRequested() {
                testCase.samples.push({
                    camera: sampler.target.camera,
                    flying: sampler.target.flying,
                    earthMoon: sampler.target.earthMoonActive
                });
            }
        }

        // The Earth's maps of every view here: the small fixtures.
        readonly property var maps: ({ dayMap: fixture("grey.png"), nightMap: fixture("night-black.png"), normalSpecularMap: fixture("flat.png") })

        // --- Helpers ------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/pacing/fixtures/" + name).toString();
        }

        // A Moon map no other view of this process has loaded.
        function freshMap() {
            verify(nextMap < 12, "out of fixture Moon maps");
            return fixture("moon-view-" + (nextMap++) + ".jpg");
        }

        // Creates a view with the given properties (by default Whole Earth over the place at the
        // gibbous instant, frozen clock, 4K landscape pacing size), waits until it is shown and
        // settled and returns { view, scheduler }.
        function create(props) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const view = createTemporaryObject(component, root, Object.assign({ width: root.width, height: root.height,
                view: "wholeEarth", lat: place.lat, lon: place.lon, cloudMode: "off", motion: "fixed", timeScale: 0,
                clockStart: gibbous, nightSky: false, solarEclipse: false, pixelWidth: landscape4k.w,
                pixelHeight: landscape4k.h }, maps, props));
            verify(view, "EarthView could not be instantiated");
            const scheduler = findChild(view, "redrawScheduler");
            verify(scheduler, "RedrawScheduler 'redrawScheduler' not found");
            const r = { view: view, scheduler: scheduler };
            frameSpy.target = view.Window.window;
            verify(frameSpy.valid, "the window does not expose frameSwapped");
            tryVerify(() => view.ready, 30000, "the view did not become ready");
            if (view.nightSky) {
                tryVerify(() => findChild(view, "nightSky") !== null && findChild(view, "nightSky").ready, 30000,
                    "the night sky did not become ready");
                const milkyWay = findChild(view, "milkyWay"), milkyWayImage = findChild(view, "milkyWayImage");
                tryVerify(() => milkyWayImage.status !== Image.Loading && (milkyWayImage.status !== Image.Ready || milkyWay.shown),
                    30000, "the Milky Way map did not settle");
            }
            if (view.earthMoon && view.skyMoonMap.toString().indexOf("missing") < 0)
                tryVerify(() => moon(r).visible, 30000, "the view's Moon is not drawn");
            const effect = findChild(view, "earthEffect");
            verify(effect.status !== ShaderEffect.Error, "shader error: " + effect.log);
            // The first frame that draws the globe compiles its shader, for many seconds on a loaded
            // host, so it is waited for as a frame in flight.
            drainFrames(view.Window.window);
            if (view.timeScale === 0)
                settle(200);
            return r;
        }

        function moon(r) {
            return findChild(r.view, "viewMoon");
        }

        function moonImage(r) {
            return findChild(r.view, "viewMoonImage");
        }

        function settle(quietMs) {
            for (let i = 0; i < 50; ++i) {
                frameSpy.clear();
                wait(quietMs);
                if (frameSpy.count === 0)
                    return;
            }
            fail("frames kept arriving");
        }

        // Asks the window for a frame and waits until a frame synchronised after the request has
        // been swapped, so no frame of an earlier update is still in flight.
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

        function countFrames(ms) {
            frameSpy.clear();
            wait(ms);
            return frameSpy.count;
        }

        // Follows a running view, drained before, for count scheduler updates, however long they take: a
        // machine too busy to run the GUI thread in time makes them late, and a count over a fixed real
        // time would measure the machine. Returns the updates recorded (in each one's frameRequested: the
        // instant of the update before it and the interval and wait that one armed) and, over the whole
        // window, the updates and frames counted and the real time that passed.
        function followUpdates(r, count) {
            const records = [];
            const updates = r.scheduler.updateCount;
            let armedAt = r.scheduler.timeMs;
            const onUpdate = () => {
                records.push({ armedAt: armedAt, intervalMs: r.scheduler.intervalMs, waitMs: r.scheduler.timerIntervalMs });
                armedAt = r.scheduler.timeMs;
            };
            r.scheduler.frameRequested.connect(onUpdate);
            frameSpy.clear();
            const start = Date.now();
            tryVerify(() => records.length >= count, 30000, "the view did not make " + count + " updates");
            r.scheduler.frameRequested.disconnect(onUpdate);
            return { records: records, updates: r.scheduler.updateCount - updates, frames: frameSpy.count,
                elapsedMs: Date.now() - start };
        }

        // Checks a run of followUpdates against the rule: ruleAt(t) is the interval, real ms, of an update
        // that shows the instant t, within a relative 1e-6. Every update armed the timer with the rule's
        // interval at its own instant, whole ms rounded up and shortened by its lateness (by at most half),
        // requested one frame and has it, within 2: one may be in flight at each end of the run. No more
        // updates came than the rule allows in the time that passed. A late machine makes them fewer, never
        // more.
        function checkRate(run, label, ruleAt) {
            run.records.forEach((u, i) => {
                const at = label + ": update " + (i + 1) + ": ", rule = ruleAt(u.armedAt);
                verify(Math.abs(u.intervalMs - rule) <= 1e-6 * rule, at + "interval " + u.intervalMs + ", rule " + rule);
                verify(u.waitMs <= Math.ceil(u.intervalMs) && u.waitMs >= Math.floor(u.intervalMs / 2),
                    at + "timer armed with " + u.waitMs + ", interval " + u.intervalMs);
            });
            compare(run.updates, run.records.length, label + ": every update requests one frame");
            const most = run.elapsedMs / Math.min(...run.records.map(u => u.intervalMs)) * (1 + bandHigh) + 1;
            verify(run.updates <= most, label + ": " + run.updates + " updates in " + run.elapsedMs + " ms, at most " + most.toFixed(1));
            verify(Math.abs(run.frames - run.updates) <= 2, label + ": " + run.frames + " frames, " + run.updates + " updates");
        }

        function runText(run) {
            const waits = run.records.map(u => u.waitMs);
            return run.updates + " updates and " + run.frames + " frames in " + run.elapsedMs + " ms, armed waits " + Math.min(...waits)
                + " to " + Math.max(...waits) + " ms";
        }

        // The updates of a run per simulated minute, for the log.
        function runFpm(run, timeScale) {
            return (run.updates / (run.elapsedMs * timeScale / 60000)).toFixed(3);
        }

        function sameCamera(a, b) {
            return cameraKeys.every(k => Math.abs(a[k] - b[k]) <= 1e-9 * Math.max(1, Math.abs(b[k])));
        }

        function cameraText(c) {
            return cameraKeys.map(k => k + "=" + c[k]).join(" ");
        }

        // The Earth & Moon camera for the scheduler's instant and pacing size.
        function viewCamera(r) {
            return EarthMoon.earthMoonParams(r.scheduler.timeMs, r.view.pixelWidth, r.view.pixelHeight);
        }

        // The camera of a built-in view over the place.
        function presetCamera(name) {
            return Object.assign({ lat: place.lat, lon: place.lon }, Camera.viewPreset(name));
        }

        function startSampling(r) {
            samples = [];
            sampler.target = r.scheduler;
            flyingSpy.target = r.scheduler;
            flyingSpy.clear();
        }

        function stopSampling() {
            sampler.target = null;
        }

        // The scheduler's inputs in the view at the instant t: the view's camera at t and one step
        // later, with the stars' term while the night sky is on and the camera dark.
        function ruleInputs(res, t, nightSky) {
            const camera = EarthMoon.earthMoonParams(t, res.w, res.h);
            const dark = Sky.exposureAt(camera.lat, camera.lon, t).dark;
            return {
                timeMs: t,
                camera: camera,
                cameraLater: EarthMoon.earthMoonParams(t + Pacing.EARTH_MOON_PACING.stepMs, res.w, res.h),
                pixelWidth: res.w,
                pixelHeight: res.h,
                skyTerm: nightSky && Pacing.skyEntersPacing(dark)
            };
        }

        // The view's image speed (pacing.mjs earthMoonPxPerSec), device pixels per simulated second.
        function speed(res, t, nightSky) {
            return Pacing.earthMoonPxPerSec(ruleInputs(res, t, nightSky));
        }

        // The scheduler's rule in the view (pacing.mjs earthMoonIntervalMs).
        function rule(res, t, timeScale, nightSky) {
            return Pacing.earthMoonIntervalMs(Object.assign(ruleInputs(res, t, nightSky), {
                maxFps: Pacing.DEFAULT_MAX_FPS,
                maxIntervalMs: Pacing.DEFAULT_MAX_INTERVAL_MS,
                timeScale: timeScale
            }));
        }

        // The time warp that makes the view's interval targetInterval (neither clamp binding).
        function warpFor(res, t, nightSky) {
            const pxPerSec = speed(res, t, nightSky);
            verify(pxPerSec > 0, "the view moves");
            const timeScale = 1000 * Pacing.EARTH_MOON_PACING.thresholdPx / pxPerSec / targetInterval;
            verify(Math.abs(rule(res, t, timeScale, nightSky) - targetInterval) < 1e-6, "neither clamp binds");
            return timeScale;
        }

        function initTestCase() {
            console.log("GraphicsInfo: api " + GraphicsInfo.api + ", OpenGL " + GraphicsInfo.majorVersion + "."
                + GraphicsInfo.minorVersion + ", profile " + GraphicsInfo.profile);
            const camera = EarthMoon.earthMoonParams(crescent, landscape4k.w, landscape4k.h);
            verify(Pacing.skyEntersPacing(Sky.exposureAt(camera.lat, camera.lon, crescent).dark), "the crescent's camera is dark");
        }

        // No view of this test made a live-cloud or an aurora request or one for the ISS's orbit.
        function cleanupTestCase() {
            compare(JSON.stringify(Clouds.sharedHub.requestLog), "[]", "live-cloud requests were made");
            compare(JSON.stringify(Aurora.sharedAgent.requestLog), "[]", "aurora requests were made");
            compare(JSON.stringify(OrbitAgent.sharedAgent.requestLog), "[]", "requests for the ISS's orbit were made");
        }

        // --- The rate -----------------------------------------------------------------------

        function test_rate_data() {
            const rows = [];
            for (const res of [landscape4k, portrait4k]) {
                rows.push({ tag: "gibbous " + res.name, res: res, t: gibbous });
                rows.push({ tag: "lunar eclipse " + res.name, res: res, t: eclipse });
            }
            return rows;
        }

        // The view's own image speed sets the interval: the updates follow the rule for the
        // view's camera at their instants (checkRate).
        function test_rate(data) {
            const raw = rule(data.res, data.t, 1, false);
            const pxPerSec = speed(data.res, data.t, false);
            const timeScale = warpFor(data.res, data.t, false);
            const r = create({ view: "earthMoon", clockStart: data.t, timeScale: timeScale, pixelWidth: data.res.w,
                pixelHeight: data.res.h, skyMoonMap: fixture("moon-view-rate.jpg") });
            verify(Math.abs(r.scheduler.intervalMs / targetInterval - 1) < 0.02, "scheduler interval " + r.scheduler.intervalMs);
            verify(!r.scheduler.flying);
            drainFrames(r.view.Window.window);
            const run = followUpdates(r, period / targetInterval);
            console.log("earthmoon rate " + data.tag + ": " + pxPerSec.toFixed(5) + " px/s, computed "
                + Pacing.framesPerMinute(raw).toFixed(3) + " fpm (unclamped " + (60 * pxPerSec).toFixed(3) + "), measured " + runFpm(run, timeScale) + " fpm (" + runText(run)
                + " at time warp " + timeScale.toFixed(1) + ")");
            checkRate(run, data.tag, t => rule(data.res, t, timeScale, false));
        }

        function test_rateStars_data() {
            return [landscape4k, portrait4k].map(res => ({ tag: res.name, res: res }));
        }

        // The night sky on with the view's camera in deep night: the stars' term enters the interval.
        function test_rateStars(data) {
            const withoutStars = rule(data.res, crescent, 1, false);
            const raw = rule(data.res, crescent, 1, true);
            verify(speed(data.res, crescent, true) > speed(data.res, crescent, false), "the stars' term binds");
            const timeScale = warpFor(data.res, crescent, true);
            const r = create({ view: "earthMoon", clockStart: crescent, timeScale: timeScale, nightSky: true,
                pixelWidth: data.res.w, pixelHeight: data.res.h, skyMoonMap: fixture("moon-view-rate.jpg") });
            verify(Math.abs(r.scheduler.intervalMs / targetInterval - 1) < 0.02, "scheduler interval " + r.scheduler.intervalMs);
            drainFrames(r.view.Window.window);
            const run = followUpdates(r, period / targetInterval);
            console.log("earthmoon rate with the stars " + data.tag + ": computed " + Pacing.framesPerMinute(raw).toFixed(3)
                + " fpm (without the stars " + Pacing.framesPerMinute(withoutStars).toFixed(3) + "), " + runText(run));
            checkRate(run, data.tag, t => rule(data.res, t, timeScale, true));
        }

        // --- The cut ------------------------------------------------------------------------

        // Entering the view: one update for the switch showing the view's camera, no flight, one
        // more when the Moon map is ready, then nothing.
        function test_cutEntering() {
            const r = create({ skyMoonMap: freshMap() });
            const flightMs = r.view.flightDurationMs;
            drainFrames(r.view.Window.window);
            const updates = r.scheduler.updateCount;
            startSampling(r);
            r.view.view = "earthMoon";
            tryVerify(() => moonImage(r).status === Image.Ready, 30000, "the Moon map did not load");
            tryVerify(() => moon(r).visible, 5000, "the view's Moon is not drawn");
            wait(300);
            settle(200);
            stopSampling();
            compare(r.scheduler.updateCount - updates, 2, "one update for the switch and one for the Moon map");
            compare(samples.length, 2);
            verify(samples[0].earthMoon, "the first update shows the view");
            verify(!samples[0].flying && !samples[1].flying, "no flight");
            compare(flyingSpy.count, 0, "flying never changed");
            compare(r.view.flightDurationMs, flightMs, "no flight started");
            verify(sameCamera(samples[0].camera, viewCamera(r)), "the view's camera at once: " + cameraText(samples[0].camera));
            verify(sameCamera(r.view.cameraParams, viewCamera(r)));
            drainFrames(r.view.Window.window);
            compare(countFrames(period), 0, "frames after the cut");
            compare(r.scheduler.updateCount - updates, 2);
        }

        function test_cutLeaving_data() {
            return [{ tag: "to wholeEarth", to: "wholeEarth" }, { tag: "to closeUp", to: "closeUp" }];
        }

        // Leaving the view: one update showing the target, no flight; the Moon item and its map gone.
        function test_cutLeaving(data) {
            const r = create({ view: "earthMoon", skyMoonMap: freshMap() });
            verify(moon(r).visible);
            const flightMs = r.view.flightDurationMs;
            drainFrames(r.view.Window.window);
            const updates = r.scheduler.updateCount;
            startSampling(r);
            r.view.view = data.to;
            tryVerify(() => r.scheduler.updateCount > updates, 1000, "no update for the switch");
            wait(300);
            settle(200);
            stopSampling();
            compare(r.scheduler.updateCount - updates, 1, "one update for the switch");
            verify(!samples[0].earthMoon && !samples[0].flying);
            compare(flyingSpy.count, 0, "flying never changed");
            compare(r.view.flightDurationMs, flightMs);
            verify(sameCamera(r.view.cameraParams, presetCamera(data.to)), "the target at once: " + cameraText(r.view.cameraParams));
            compare(moonImage(r).source.toString(), "", "the Moon map is released");
            verify(!moon(r).visible, "no view Moon");
            drainFrames(r.view.Window.window);
            compare(countFrames(period), 0, "frames after the cut");
        }

        function test_cutBothOrders_data() {
            return [
                { tag: "entering, zoom then view", entering: true, zoomFirst: true },
                { tag: "entering, view then zoom", entering: true, zoomFirst: false },
                { tag: "leaving, zoom then view", entering: false, zoomFirst: true },
                { tag: "leaving, view then zoom", entering: false, zoomFirst: false }
            ];
        }

        // A camera entry and the view changed in one event-loop turn: always the cut, whichever
        // handler runs first.
        function test_cutBothOrders(data) {
            const r = create({ view: data.entering ? "closeUp" : "earthMoon", skyMoonMap: freshMap() });
            drainFrames(r.view.Window.window);
            const updates = r.scheduler.updateCount;
            startSampling(r);
            const target = data.entering ? "earthMoon" : "closeUp";
            if (data.zoomFirst) {
                r.view.zoom = 1.7;
                r.view.view = target;
            } else {
                r.view.view = target;
                r.view.zoom = 1.7;
            }
            if (data.entering)
                tryVerify(() => moonImage(r).status === Image.Ready && moon(r).visible, 30000, "the view's Moon is not drawn");
            tryVerify(() => r.scheduler.updateCount > updates, 1000, "no update for the switch");
            wait(300);
            settle(200);
            stopSampling();
            compare(r.scheduler.updateCount - updates, data.entering ? 2 : 1, "one update for the switch"
                + (data.entering ? " and one for the Moon map" : ""));
            compare(flyingSpy.count, 0, "no flight");
            verify(!r.view.flying);
            const expected = data.entering ? viewCamera(r) : Object.assign(presetCamera("closeUp"), { zoom: 1.7 });
            verify(sameCamera(samples[0].camera, expected), "the target at once: " + cameraText(samples[0].camera));
        }

        // --- Ignored entries ----------------------------------------------------------------

        function test_ignoredEntries_data() {
            return [
                { tag: "zoom", key: "zoom", value: 2.5 },
                { tag: "pitch", key: "pitch", value: 30 },
                { tag: "heading", key: "heading", value: 90 },
                { tag: "tilt", key: "tilt", value: 15 },
                { tag: "fov", key: "fov", value: 50 },
                { tag: "shiftX", key: "shiftX", value: 0.5 },
                { tag: "shiftY", key: "shiftY", value: -0.5 },
                { tag: "lat", key: "lat", value: -33 },
                { tag: "lon", key: "lon", value: 151 },
                { tag: "motion orbit", key: "motion", value: "orbit" },
                { tag: "motion sun", key: "motion", value: "sun" },
                { tag: "orbitSpeed", key: "orbitSpeed", value: 3 },
                { tag: "sunOffset", key: "sunOffset", value: 40 }
            ];
        }

        // In the view, the camera entries, the place and the motion do not move the camera: no
        // frame, no update, no flight.
        function test_ignoredEntries(data) {
            const r = create({ view: "earthMoon", skyMoonMap: fixture("moon-view-rate.jpg") });
            const before = r.view.cameraParams;
            drainFrames(r.view.Window.window);
            const updates = r.scheduler.updateCount;
            flyingSpy.target = r.scheduler;
            flyingSpy.clear();
            verify(r.view[data.key] !== data.value);
            r.view[data.key] = data.value;
            compare(r.view[data.key], data.value);
            compare(countFrames(period), 0, "frames after changing " + data.key);
            compare(r.scheduler.updateCount, updates, "updates after changing " + data.key);
            compare(flyingSpy.count, 0, "no flight");
            verify(sameCamera(r.view.cameraParams, before), "the camera did not move: " + cameraText(r.view.cameraParams));
        }

        // A size change in the view re-fits the camera with one update and no flight.
        function test_orientationChange() {
            const r = create({ view: "earthMoon", skyMoonMap: fixture("moon-view-rate.jpg") });
            drainFrames(r.view.Window.window);
            const updates = r.scheduler.updateCount;
            startSampling(r);
            r.view.pixelWidth = portrait4k.w;
            r.view.pixelHeight = portrait4k.h;
            tryVerify(() => r.scheduler.updateCount > updates, 1000, "no update for the size change");
            wait(300);
            settle(200);
            stopSampling();
            compare(r.scheduler.updateCount - updates, 1, "one update for the size change");
            compare(flyingSpy.count, 0, "no flight");
            const portrait = EarthMoon.earthMoonParams(r.scheduler.timeMs, portrait4k.w, portrait4k.h);
            verify(sameCamera(r.view.cameraParams, portrait), "the portrait fit: " + cameraText(r.view.cameraParams));
            verify(r.view.cameraParams.fov !== EarthMoon.earthMoonParams(r.scheduler.timeMs, landscape4k.w, landscape4k.h).fov,
                "the fit changed");
        }

        // --- Paused -------------------------------------------------------------------------

        // Paused in the view: zero frames, the timer stopped, no boost; a view switch while paused is
        // a cut with the update on resume, both ways.
        function test_paused() {
            const timeScale = warpFor(landscape4k, gibbous, false) * targetInterval / 300;
            const r = create({ view: "earthMoon", timeScale: timeScale, skyMoonMap: fixture("moon-view-rate.jpg") });
            verify(countFrames(900) >= 2, "the view draws before the pause");
            r.view.pauseRequested = true;
            verify(r.view.paused);
            drainFrames(r.view.Window.window);
            let updates = r.scheduler.updateCount;
            compare(countFrames(period), 0, "frames while paused");
            compare(r.scheduler.updateCount, updates, "updates while paused");
            verify(!r.scheduler.timerRunning, "timer stopped");
            verify(!r.scheduler.boosting, "no boost");

            // Leaving while paused: nothing until resume, then one update and no flight.
            flyingSpy.target = r.scheduler;
            flyingSpy.clear();
            r.view.view = "wholeEarth";
            wait(300);
            compare(r.scheduler.updateCount, updates, "no update while paused");
            compare(frameSpy.count, 0);
            r.view.pauseRequested = false;
            verify(!r.view.paused);
            compare(r.scheduler.updateCount, updates + 1, "one update on resume");
            verify(!r.scheduler.earthMoonActive);
            verify(sameCamera(r.view.cameraParams, presetCamera("wholeEarth")), "the target at once");
            compare(flyingSpy.count, 0, "no flight");

            // Entering while paused: the same; the Moon map loads after the resume.
            r.view.pauseRequested = true;
            drainFrames(r.view.Window.window);
            updates = r.scheduler.updateCount;
            r.view.view = "earthMoon";
            wait(300);
            compare(r.scheduler.updateCount, updates, "no update while paused");
            r.view.pauseRequested = false;
            compare(r.scheduler.updateCount, updates + 1, "one update on resume");
            verify(r.scheduler.earthMoonActive);
            verify(sameCamera(r.view.cameraParams, viewCamera(r)), "the view's camera at once");
            compare(flyingSpy.count, 0, "no flight");
        }

        // A Moon map that becomes ready while the view is paused draws nothing until the update on
        // resume.
        function test_pausedDuringLoad() {
            const r = create({ skyMoonMap: freshMap() });
            let statusAtPause = -1;
            const pauseOnRequest = () => {
                if (moonImage(r).source.toString() === "")
                    return;
                Qt.callLater(() => {
                    statusAtPause = moonImage(r).status;
                    r.view.pauseRequested = true;
                });
            };
            moonImage(r).sourceChanged.connect(pauseOnRequest);
            r.view.view = "earthMoon";
            tryVerify(() => r.view.paused, 5000, "the view did not pause");
            moonImage(r).sourceChanged.disconnect(pauseOnRequest);
            compare(statusAtPause, Image.Loading, "paused while the map loads");
            drainFrames(r.view.Window.window);
            const updates = r.scheduler.updateCount;
            frameSpy.clear();
            tryVerify(() => moonImage(r).status === Image.Ready, 30000, "the map did not load");
            wait(1000);
            compare(frameSpy.count, 0, "frames while paused");
            compare(r.scheduler.updateCount, updates, "updates while paused");
            verify(!moon(r).visible, "the Moon is not drawn before an update");
            wait(300);

            r.view.pauseRequested = false;
            verify(!r.view.paused);
            compare(r.scheduler.updateCount, updates + 1, "one update on resume");
            verify(moon(r).visible, "the Moon is drawn after the update");
            wait(1000);
            verify(frameSpy.count >= 1, "a frame rendered on resume");
            compare(r.scheduler.updateCount, updates + 1);
        }

        // A missing Moon map: one warning, no Moon, no update for the error.
        function test_mapError() {
            // ignoreWarning consumes the first matching warning; failOnWarning fails the test on any further one.
            ignoreWarning(warning);
            failOnWarning(warning);
            const r = create({ skyMoonMap: fixture("moon-view-missing.jpg") });
            drainFrames(r.view.Window.window);
            const updates = r.scheduler.updateCount;
            r.view.view = "earthMoon";
            tryVerify(() => moonImage(r).status === Image.Error, 30000, "the map does not end in an error");
            wait(300);
            settle(200);
            compare(r.scheduler.updateCount - updates, 1, "one update for the switch, none for the error");
            verify(!moon(r).visible, "no Moon");
            verify(r.view.ready, "the Earth is drawn");
            verify(sameCamera(r.view.cameraParams, viewCamera(r)));
        }

        // --- Info line ----------------------------------------------------------------------

        // How late after its boundary a text change may come, real milliseconds (tst_infoline.qml).
        readonly property real lateToleranceMs: 150

        // The live clouds, the Sun's live image, the auroras and the ISS off: no view may reach the live
        // cloud server, NASA's SDO server, NOAA's SWPC server or CelesTrak.
        function wallpaperConfig(entries) {
            return Object.assign({ Clouds: "off", SunLiveImage: false, NightSky: false, Auroras: false, Iss: false,
                PlaceChosen: true, PlaceName: "Prague", PlaceLatitude: 50.09, PlaceLongitude: 14.42, Motion: "fixed" }, entries);
        }

        function createWallpaper(configuration) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/WallpaperView.qml"));
            compare(component.status, Component.Ready, "WallpaperView.qml failed to load: " + component.errorString());
            const wallpaper = createTemporaryObject(component, root, { width: root.width, height: root.height, configuration: configuration });
            verify(wallpaper, "WallpaperView could not be instantiated");
            const view = findChild(wallpaper, "earthView");
            verify(view, "EarthView 'earthView' not found");
            // In the same turn as the creation, so the view never draws the shipped maps, for which
            // the globe's shader would be compiled again.
            Object.assign(view, maps);
            frameSpy.target = view.Window.window;
            tryVerify(() => view.ready, 30000, "the view did not become ready");
            return { wallpaper: wallpaper, view: view, scheduler: findChild(view, "redrawScheduler") };
        }

        // The first minute boundary at or after `from` at which the rule's state is `state`.
        function firstMinuteWith(state, from) {
            let m = Pacing.minuteFloor(from) + (from % 60000 === 0 ? 0 : 60000);
            while (Shadow.lunarEclipseInProgress(m) !== state)
                m += 60000;
            return m;
        }

        function test_lunarNotice_data() {
            const rows = [];
            for (const view of ["wholeEarth", "earthMoon"]) {
                rows.push({ tag: view + " first contact", view: view, contact: Date.parse("2025-03-14T05:09:33Z"), shows: true });
                rows.push({ tag: view + " last contact", view: view, contact: Date.parse("2025-03-14T08:47:48Z"), shows: false });
            }
            return rows;
        }

        function test_lunarNotice(data) {
            const r = createWallpaper(wallpaperConfig({ InfoLine: true, View: data.view }));
            r.view.pixelWidth = landscape4k.w;
            r.view.pixelHeight = landscape4k.h;
            if (data.view === "earthMoon")
                tryVerify(() => moon(r).visible, 30000, "the view's Moon is not drawn");
            const window = r.view.Window.window;
            drainFrames(window);
            // One simulated minute lasts 2 s; the window starts 3 minutes before the switch.
            const scale = 30;
            const switchMinute = firstMinuteWith(data.shows, data.contact - 600000);
            verify(Math.abs(switchMinute - data.contact) <= 120000, "the rule switches within two minutes of NASA's contact");
            const start = switchMinute - 180000 + 30000;
            r.view.timeScale = scale;
            r.view.clockStart = start;
            tryVerify(() => r.scheduler.timeMs >= start && r.scheduler.timeMs < start + 60000 * scale, 5000, "no update at the new clock");
            drainFrames(window);
            compare(r.scheduler.earthMoonActive, data.view === "earthMoon");
            const line = findChild(r.wallpaper, "infoLine");
            verify(line, "the info line is loaded");
            const notice = "Lunar eclipse in progress";
            compare(line.text.indexOf(notice) >= 0, !data.shows, "the notice before the switch: " + line.text);
            const updates = [], changes = [];
            const onFrame = () => updates.push(r.scheduler.timeMs);
            const onText = () => changes.push({ text: line.text, timeMs: r.scheduler.timeMs });
            r.scheduler.frameRequested.connect(onFrame);
            line.textChanged.connect(onText);
            const end = switchMinute + 180000 + 30000;
            tryVerify(() => r.scheduler.timeMs >= end, 30000, "the clock did not reach the end of the window");
            r.scheduler.frameRequested.disconnect(onFrame);
            line.textChanged.disconnect(onText);
            // One switch of the notice, at the expected boundary.
            const flips = changes.filter((c, i) => (c.text.indexOf(notice) >= 0) !== (i === 0
                ? !data.shows : changes[i - 1].text.indexOf(notice) >= 0));
            compare(flips.length, 1, "one switch of the notice: " + JSON.stringify(changes));
            verify(flips[0].timeMs >= switchMinute && flips[0].timeMs <= switchMinute + lateToleranceMs * scale,
                "the notice switched at " + new Date(flips[0].timeMs).toISOString() + ", expected " + new Date(switchMinute).toISOString());
            compare(flips[0].text.indexOf(notice) >= 0, data.shows);
            // Updates per whole simulated minute: the view's interval with the minute ticks.
            const intervalSim = r.scheduler.intervalMs * scale;
            const expected = Pacing.framesPerMinuteWithMinuteTicks(intervalSim);
            const counts = [];
            for (let m = switchMinute - 120000; m < switchMinute + 180000; m += 60000)
                counts.push(updates.filter((t) => t >= m && t < m + 60000).length);
            console.log("lunar notice " + data.tag + ": switches at " + new Date(flips[0].timeMs).toISOString() + " ("
                + new Date(switchMinute).toISOString() + " expected, NASA " + new Date(data.contact).toISOString() + "), updates per simulated minute "
                + counts.join(",") + " (computed " + expected + " at " + intervalSim.toFixed(0) + " sim ms)");
            for (const c of counts)
                verify(Math.abs(c - expected) <= 1, "updates per simulated minute " + counts + ", computed " + expected);
        }
    }
}
