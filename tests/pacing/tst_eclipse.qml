// SPDX-License-Identifier: MIT
// Headless pacing tests of the solar eclipse's term in the assembled EarthView (build/package)
// under Mesa llvmpipe on Xvfb (tools/pacing-test.sh): a 192×108 window, pixelWidth and
// pixelHeight simulating 3840×2160 and 2160×3840, and a time warp that makes the computed interval
// 100 ms. After the pending frames are drained the view is followed for 20 scheduler updates, however
// long they take (followUpdates), and each is checked against the rule (checkRate). The clock starts at NASA's instant of
// greatest eclipse of 2024-04-08 (18:17:18.3 UT, tests/node/fixtures/solar-eclipses.json) with the
// camera over the greatest-eclipse point (25°17.2′ N, 104°08.3′ W):
// - every built-in view in "fixed" at both sizes, and Whole Earth in "orbit" and "sun" at
//   3840×2160: the scheduler's interval is the shorter of the globe's (pacing.mjs
//   redrawIntervalMs) and the eclipse's (pacing.mjs eclipseIntervalMs), both computed here for each
//   update's instant;
// - today's rate: before the eclipse on the same day, and at the eclipse with the solarEclipse
//   input off, the interval is the globe's;
// - the shadow out of frame (the camera over its antipode): the globe's interval;
// - paused during the eclipse: no frame, the timer stopped, no boost;
// - the info line's notice through WallpaperView (configuration as in tst_infoline.qml, Prague,
//   motion "fixed", 3840×2160), with the clock warped across the first and the last penumbral
//   contact while the shadow is out of frame: the notice appears at the first minute boundary at
//   which the eclipse is in progress and disappears at the first one at which it is not, and the
//   updates per simulated minute are those of the globe's interval with the minute ticks.
// Clouds and the night sky are off, so the globe and the eclipse are the only terms.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/pacing.mjs" as Pacing
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/astronomy.mjs" as Astronomy
import "../../build/package/contents/ui/shadow.mjs" as Shadow
import "../../build/package/contents/ui/aurora.mjs" as Aurora
import "../../build/package/contents/ui/issorbit.mjs" as OrbitAgent

Item {
    id: root

    width: 192
    height: 108

    TestCase {
        id: testCase

        name: "EclipsePacing"
        when: windowShown

        // The rate cases: the time warp makes the interval targetInterval real ms, and they follow the
        // updates the rule makes in period real ms (also the length of the paused window). bandHigh: how
        // far the updates may exceed the rule's rate over the time that passed (checkRate).
        readonly property int period: 2000
        readonly property real targetInterval: 100
        readonly property real bandHigh: 0.1

        // NASA's greatest eclipse of 2024-04-08.
        readonly property real geMs: Date.UTC(2024, 3, 8, 18, 17, 18, 300)
        readonly property real geLat: 25 + 17.2 / 60
        readonly property real geLon: -(104 + 8.3 / 60)
        // The same day before the first penumbral contact (15:42 UT): no eclipse in progress.
        readonly property real beforeMs: Date.UTC(2024, 3, 8, 14, 30, 0)

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        // The Earth's maps of every view here: the small fixtures.
        readonly property var maps: ({ dayMap: fixture("grey.png"), nightMap: fixture("night-black.png"), normalSpecularMap: fixture("flat.png") })

        // --- Helpers ------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/pacing/fixtures/" + name).toString();
        }

        function wrap180(a) {
            return ((a % 360) + 540) % 360 - 180;
        }

        function create(props) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const view = createTemporaryObject(component, root, Object.assign({
                width: root.width, height: root.height, lat: geLat, lon: geLon, cloudMode: "off", nightSky: false
            }, maps, props));
            verify(view, "EarthView could not be instantiated");
            const scheduler = findChild(view, "redrawScheduler");
            frameSpy.target = view.Window.window;
            tryVerify(() => view.ready, 30000, "the view did not become ready");
            return { view: view, scheduler: scheduler };
        }

        // Waits until the scene graph has drawn everything requested so far (tst_infoline.qml).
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

        // The camera of the motion at the instant t, for a view's parameters and the place; the orbit
        // starts at the place's longitude at origin (or as the scheduler's orbit, when given).
        function cameraAt(motion, view, place, t, origin, scheduler) {
            const preset = Camera.VIEWS[view];
            const lon = Pacing.cameraLonAt({
                motion: motion, placeLon: place.lon, timeMs: t,
                orbitOriginMs: scheduler ? scheduler.orbitOriginMs : origin, orbitBaseLon: scheduler ? scheduler.orbitBaseLon : place.lon,
                speed: Pacing.DEFAULT_ORBIT_SPEED,
                subsolarLon: motion === "sun" ? Astronomy.subsolarOfDate(t).lon : 0,
                sunOffset: Pacing.DEFAULT_SUN_OFFSET
            });
            return Object.assign({}, preset, { lat: place.lat, lon: lon });
        }

        // The globe's and the eclipse's intervals at the instant t, real ms, for timeScale.
        function intervals(motion, view, place, size, t, timeScale, limits, scheduler) {
            const preset = Camera.VIEWS[view];
            const maxFps = limits ? Pacing.DEFAULT_MAX_FPS : 1e9, maxIntervalMs = limits ? Pacing.DEFAULT_MAX_INTERVAL_MS : 1e12;
            const globe = Pacing.redrawIntervalMs({ motion: motion, speed: Pacing.DEFAULT_ORBIT_SPEED, zoom: preset.zoom,
                pitch: preset.pitch, pixelWidth: size.w, pixelHeight: size.h, maxFps: maxFps, maxIntervalMs: maxIntervalMs,
                timeScale: timeScale });
            const eclipse = Pacing.eclipseIntervalMs({
                timeMs: t, camera: cameraAt(motion, view, place, t, t, scheduler),
                cameraLater: cameraAt(motion, view, place, t + Pacing.ECLIPSE_PACING.stepMs, t, scheduler),
                pixelWidth: size.w, pixelHeight: size.h, maxFps: maxFps, maxIntervalMs: maxIntervalMs, timeScale: timeScale
            });
            return { globe: globe, eclipse: eclipse, combined: Math.min(globe, eclipse) };
        }

        // Warps the clock so that the interval at t is targetInterval, follows the updates and checks each
        // one's interval against the one computed for its instant.
        function measure(tag, motion, view, place, size, t, eclipseOn) {
            const raw = intervals(motion, view, place, size, t, 1, false);
            const expectedRaw = eclipseOn ? raw.combined : raw.globe;
            const timeScale = expectedRaw / targetInterval;
            const r = create({ view: view, lat: place.lat, lon: place.lon, motion: motion, timeScale: timeScale, clockStart: t,
                pixelWidth: size.w, pixelHeight: size.h, solarEclipse: eclipseOn });
            drainFrames(r.view.Window.window);
            const run = followUpdates(r, period / targetInterval);
            console.log("eclipse pacing " + tag + ": globe " + raw.globe.toFixed(0) + " ms, eclipse "
                + (isFinite(raw.eclipse) ? raw.eclipse.toFixed(0) + " ms" : "none") + " at real time ("
                + Pacing.framesPerMinute(raw.globe).toFixed(2) + " → " + Pacing.framesPerMinute(expectedRaw).toFixed(2)
                + " fpm); " + runText(run) + " at time warp " + timeScale.toFixed(2));
            // The rule for each update's instant: a late machine's warped clock moves on.
            checkRate(run, tag, at => {
                const now = intervals(motion, view, place, size, at, timeScale, true, r.scheduler);
                return eclipseOn ? now.combined : now.globe;
            });
            return { r: r, raw: raw };
        }

        function initTestCase() {
            verify(Shadow.solarEclipseInProgress(geMs), "an eclipse is in progress at the greatest eclipse");
            verify(!Shadow.solarEclipseInProgress(beforeMs), "no eclipse is in progress before P1");
        }

        // --- The eclipse term -------------------------------------------------------------

        function test_eclipseTerm_data() {
            const rows = [];
            for (const view of Object.keys(Camera.VIEWS))
                for (const size of [{ w: 3840, h: 2160 }, { w: 2160, h: 3840 }])
                    rows.push({ tag: view + "-fixed-" + size.w + "x" + size.h, view: view, motion: "fixed", size: size });
            for (const motion of ["orbit", "sun"])
                rows.push({ tag: "wholeEarth-" + motion + "-3840x2160", view: "wholeEarth", motion: motion, size: { w: 3840, h: 2160 } });
            return rows;
        }

        function test_eclipseTerm(data) {
            const m = measure(data.tag, data.motion, data.view, { lat: geLat, lon: geLon }, data.size, geMs, true);
            if (data.view === "wholeEarth")
                verify(isFinite(m.raw.eclipse) && m.raw.eclipse < m.raw.globe, data.tag + ": the eclipse term sets the interval");
            if (data.view === "farOut" || data.view === "sideView")
                verify(isFinite(m.raw.eclipse), data.tag + ": the shadow is in frame");
        }

        // --- Today's rate -------------------------------------------------------------------

        function test_todaysRate_data() {
            return [
                { tag: "before the eclipse", t: beforeMs, eclipseOn: true },
                { tag: "eclipse input off", t: geMs, eclipseOn: false }
            ];
        }

        function test_todaysRate(data) {
            const size = { w: 3840, h: 2160 };
            const m = measure("wholeEarth-fixed " + data.tag, "fixed", "wholeEarth", { lat: geLat, lon: geLon }, size, data.t, data.eclipseOn);
            const timeScale = m.raw.globe / targetInterval;
            const today = Pacing.redrawIntervalMs({ motion: "fixed", speed: Pacing.DEFAULT_ORBIT_SPEED, zoom: Camera.VIEWS.wholeEarth.zoom,
                pitch: Camera.VIEWS.wholeEarth.pitch, pixelWidth: size.w, pixelHeight: size.h, maxFps: Pacing.DEFAULT_MAX_FPS,
                maxIntervalMs: Pacing.DEFAULT_MAX_INTERVAL_MS, timeScale: timeScale });
            compare(m.r.scheduler.intervalMs, today, "today's interval");
        }

        function test_shadowOutOfFrame() {
            const antipode = { lat: -geLat, lon: wrap180(geLon + 180) };
            const size = { w: 3840, h: 2160 };
            const raw = intervals("fixed", "wholeEarth", antipode, size, geMs, 1, false);
            compare(raw.eclipse, Infinity, "no shadow point in frame over the antipode");
            measure("wholeEarth-fixed antipode", "fixed", "wholeEarth", antipode, size, geMs, true);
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
            while (Shadow.solarEclipseInProgress(m) !== state)
                m += 60000;
            return m;
        }

        function test_notice_data() {
            return [
                { tag: "first contact", contact: Date.parse("2024-04-08T15:42:10.8Z"), shows: true },
                { tag: "last contact", contact: Date.parse("2024-04-08T20:52:28.3Z"), shows: false }
            ];
        }

        function test_notice(data) {
            const r = createWallpaper(wallpaperConfig({ InfoLine: true }));
            r.view.pixelWidth = 3840;
            r.view.pixelHeight = 2160;
            const window = r.view.Window.window;
            drainFrames(window);
            // One simulated minute lasts 2 s; the window starts 3 minutes before the switch.
            const scale = 30;
            const switchMinute = firstMinuteWith(data.shows, data.contact - 600000);
            const start = switchMinute - 180000 + 30000;
            r.view.timeScale = scale;
            r.view.clockStart = start;
            tryVerify(() => r.scheduler.timeMs >= start && r.scheduler.timeMs < start + 60000 * scale, 5000, "no update at the new clock");
            drainFrames(window);
            const line = findChild(r.wallpaper, "infoLine");
            verify(line, "the info line is loaded");
            const notice = "Solar eclipse in progress";
            compare(line.text.indexOf(notice) >= 0, !data.shows, "the notice before the switch: " + line.text);
            // The shadow stays out of frame: the eclipse adds nothing to the interval.
            const camera = r.scheduler.targetCamera;
            for (let t = start; t <= switchMinute + 240000; t += 10000)
                compare(Pacing.eclipseIntervalMs({ timeMs: t, camera: camera, cameraLater: camera, pixelWidth: 3840, pixelHeight: 2160,
                    maxFps: 30, maxIntervalMs: 60000 }), Infinity, "the shadow is out of frame at " + new Date(t).toISOString());
            const updates = [], changes = [];
            const onFrame = () => updates.push(r.scheduler.timeMs);
            const onText = () => changes.push({ text: line.text, timeMs: r.scheduler.timeMs });
            r.scheduler.frameRequested.connect(onFrame);
            line.textChanged.connect(onText);
            const end = switchMinute + 180000 + 30000;
            tryVerify(() => r.scheduler.timeMs >= end, 30000, "the clock did not reach the end of the window");
            r.scheduler.frameRequested.disconnect(onFrame);
            line.textChanged.disconnect(onText);
            // One text change per boundary; the notice switches at the expected one.
            const flips = changes.filter((c, i) => (c.text.indexOf(notice) >= 0) !== (i === 0
                ? !data.shows : changes[i - 1].text.indexOf(notice) >= 0));
            compare(flips.length, 1, "one switch of the notice: " + JSON.stringify(changes));
            verify(flips[0].timeMs >= switchMinute && flips[0].timeMs <= switchMinute + lateToleranceMs * scale,
                "the notice switched at " + new Date(flips[0].timeMs).toISOString() + ", expected " + new Date(switchMinute).toISOString());
            compare(flips[0].text.indexOf(notice) >= 0, data.shows);
            // Updates per whole simulated minute: the globe's interval with the minute ticks.
            const intervalSim = r.scheduler.intervalMs * scale;
            const expected = Pacing.framesPerMinuteWithMinuteTicks(intervalSim);
            const counts = [];
            for (let m = switchMinute - 120000; m < switchMinute + 180000; m += 60000)
                counts.push(updates.filter((t) => t >= m && t < m + 60000).length);
            console.log("eclipse notice " + data.tag + ": switches at " + new Date(flips[0].timeMs).toISOString() + " ("
                + new Date(switchMinute).toISOString() + " expected), text changes " + changes.length + ", updates per simulated minute "
                + counts.join(",") + " (computed " + expected + " at " + intervalSim.toFixed(0) + " sim ms)");
            for (const c of counts)
                verify(Math.abs(c - expected) <= 1, "updates per simulated minute " + counts + ", computed " + expected);
        }

        // --- Pause --------------------------------------------------------------------------

        function test_pausedDuringEclipse() {
            const size = { w: 3840, h: 2160 };
            const m = measure("wholeEarth-fixed before the pause", "fixed", "wholeEarth", { lat: geLat, lon: geLon }, size, geMs, true);
            const r = m.r;
            r.view.pauseRequested = true;
            verify(r.view.paused);
            drainFrames(r.view.Window.window);
            const updates = r.scheduler.updateCount;
            frameSpy.clear();
            // drainFrames requested one more window frame; wait until it has been swapped.
            wait(100);
            compare(countFrames(period), 0, "frames while paused during the eclipse");
            compare(r.scheduler.updateCount, updates, "no update while paused");
            verify(!r.scheduler.timerRunning, "timer stopped");
            verify(!r.scheduler.boosting, "no boost");
        }

        // No view of this test made an aurora request or one for the ISS's orbit.
        function cleanupTestCase() {
            compare(JSON.stringify(Aurora.sharedAgent.requestLog), "[]", "aurora requests were made");
            compare(JSON.stringify(OrbitAgent.sharedAgent.requestLog), "[]", "requests for the ISS's orbit were made");
        }
    }
}
