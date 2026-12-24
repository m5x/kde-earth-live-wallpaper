// SPDX-License-Identifier: MIT
// Headless pacing tests of the night sky's constellations (SkyLabels.qml in the assembled
// EarthView, build/package, see tools/build.sh) under Mesa llvmpipe on Xvfb
// (tools/pacing-test.sh). Frames are counted with a SignalSpy on the window's frameSwapped, as in
// tests/pacing/tst_skypacing.qml: the time warp makes each computed interval 100 ms. The running orbit,
// with and without the constellations, is followed for 20 scheduler updates, however long they take
// (followUpdates). At Prague Castle in deep night:
// - the layout runs once per scheduler update and never otherwise, every update arms the next one
//   with the night sky's interval, to which the constellations add no update, and draws one frame;
// - a settled view with a frozen clock draws and lays out nothing;
// - switching the constellations on redraws only through the scheduler's updates;
// - zero frames, updates and layouts while paused with the constellations on; a switch while paused
//   takes effect in the one update on resume;
// - with the constellations off, or with the night sky off, nothing of them exists and the interval
//   is the night sky's, or the globe's.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/pacing.mjs" as Pacing
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/sky.mjs" as Sky
import "../../build/package/contents/ui/clouds.mjs" as Clouds

Item {
    id: root

    width: 192
    height: 108

    TestCase {
        id: testCase

        name: "SkyLabelsPacing"
        when: windowShown

        // Real observation period of the zero-frame windows, milliseconds; the rate cases follow the
        // updates the rule makes in it.
        readonly property int period: 2000
        // Target real interval of the rate cases, milliseconds.
        readonly property real targetInterval: 100
        // How far the updates may exceed the rule's rate over the time that passed (checkOrbit).
        readonly property real bandHigh: 0.1
        // Prague Castle and a deep-night instant there.
        readonly property var place: ({ lat: 50.09, lon: 14.40 })
        readonly property real darkTime: Date.parse("2024-12-21T23:00:00Z")
        readonly property var landscape4k: ({ w: 3840, h: 2160 })

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        // --- Helpers ------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/pacing/fixtures/" + name).toString();
        }

        // Creates an EarthView at the place with clouds off and the given properties; returns
        // { view, scheduler }.
        function create(props) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const view = createTemporaryObject(component, root, Object.assign({ width: root.width, height: root.height,
                cloudMode: "off", lat: place.lat, lon: place.lon, clockStart: darkTime,
                dayMap: fixture("grey.png"), nightMap: fixture("night-black.png"), normalSpecularMap: fixture("flat.png") }, props));
            verify(view, "EarthView could not be instantiated");
            const scheduler = findChild(view, "redrawScheduler");
            verify(scheduler, "RedrawScheduler 'redrawScheduler' not found");
            return { view: view, scheduler: scheduler };
        }

        // Waits until the view shows the globe (with the night sky on, the stars and a settled Milky
        // Way map; with the constellations on too, their line table shown) and has swapped every frame
        // requested so far (drainFrames), the first of which compiles the globe's shader; returns the
        // drain, the frames swapped while draining and its real duration, for the log.
        function waitShown(r) {
            frameSpy.target = r.view.Window.window;
            verify(frameSpy.valid, "the window does not expose frameSwapped");
            tryVerify(() => r.view.ready, 30000, "the view did not become ready");
            if (r.view.nightSky) {
                tryVerify(() => findChild(r.view, "nightSky") !== null && findChild(r.view, "nightSky").ready, 30000,
                    "the night sky did not become ready");
                const milkyWay = findChild(r.view, "milkyWay"), milkyWayImage = findChild(r.view, "milkyWayImage");
                tryVerify(() => milkyWayImage.status !== Image.Loading && (milkyWayImage.status !== Image.Ready || milkyWay.shown),
                    30000, "the Milky Way map did not settle");
                if (r.view.skyLabels)
                    tryVerify(() => findChild(r.view, "skyLabels") !== null && findChild(r.view, "skyLabels").ready, 30000,
                        "the constellations did not become ready");
            }
            const effect = findChild(r.view, "earthEffect");
            verify(effect.status !== ShaderEffect.Error, "shader error: " + effect.log);
            frameSpy.clear();
            const drainStart = Date.now();
            drainFrames(r.view.Window.window);
            return frameSpy.count + " frames in " + (Date.now() - drainStart) + " ms";
        }

        // Waits until the scene graph has drawn everything requested so far: requests one more
        // frame and waits for a swap that follows a synchronisation made after the request. The
        // first swap after the request is not enough, because it can be that of an earlier
        // frame while the first frame drawing the decoded maps, the stars and the constellations'
        // names is still in flight: on a loaded host that frame can hold the render thread for
        // seconds while the GUI thread's next sync blocks behind it, so a window started then counts
        // too few updates and frames, or a frame of a settled view.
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

        // Waits until no frame has been swapped for quietMs.
        function settle(quietMs) {
            for (let i = 0; i < 50; ++i) {
                frameSpy.clear();
                wait(quietMs);
                if (frameSpy.count === 0)
                    return;
            }
            fail("frames kept arriving");
        }

        function countFrames(ms) {
            frameSpy.clear();
            wait(ms);
            return frameSpy.count;
        }

        // Pauses the view and waits until no frame of the time before the pause is in flight; returns
        // the drains, for the log. The frame of the last update before the pause is still to be drawn,
        // and on a loaded host it can take longer than any fixed wait, so the frames requested so far
        // are drained. A pause also draws one frame of its own, swapped 20 to 40 ms after it on an idle
        // host: the first drain can leave that frame in flight on a loaded one, and the second, made
        // at least 50 ms (tryVerify's step) after the pause, waits for it.
        function pauseAndDrain(r) {
            r.view.pauseRequested = true;
            verify(r.view.paused);
            frameSpy.clear();
            const drainStart = Date.now();
            drainFrames(r.view.Window.window);
            drainFrames(r.view.Window.window);
            return frameSpy.count + " frames in " + (Date.now() - drainStart) + " ms after the pause";
        }

        // Follows a running orbit, drained before, for count scheduler updates, however long they take, with
        // the constellations (labels) or without them (null). Returns the updates recorded (in each one's
        // frameRequested, after its layout: the interval in effect and the wait armed before it, the
        // layouts so far) and, over the whole window, the updates, layouts and frames counted and the real time
        // that passed. The last update's frame may still be in flight at the end.
        function followUpdates(r, labels, count) {
            const records = [];
            const layoutCount = () => labels ? labels.layoutCount : 0;
            const layouts = layoutCount(), updates = r.scheduler.updateCount;
            const onUpdate = () => {
                records.push({ intervalMs: r.scheduler.intervalMs, waitMs: r.scheduler.timerIntervalMs,
                    layouts: layoutCount() - layouts });
            };
            r.scheduler.frameRequested.connect(onUpdate);
            frameSpy.clear();
            const start = Date.now();
            tryVerify(() => records.length >= count, 30000, "the orbit did not make " + count + " updates");
            r.scheduler.frameRequested.disconnect(onUpdate);
            return { records: records, updates: r.scheduler.updateCount - updates, layouts: layoutCount() - layouts,
                frames: frameSpy.count, elapsedMs: Date.now() - start };
        }

        // Checks a run of followUpdates of an orbit whose interval stays intervalMs: every update armed the
        // timer with it, shortened by its own lateness (by at most half), requested one frame and has it,
        // within 2; no more updates came than the interval allows in the time that passed.
        function checkOrbit(run, intervalMs) {
            run.records.forEach((u, i) => {
                const label = "update " + (i + 1) + ": ";
                verify(Math.abs(u.intervalMs - intervalMs) < 1e-6, label + "the night sky's interval: " + u.intervalMs + " against " + intervalMs);
                verify(u.waitMs <= Math.ceil(u.intervalMs) && u.waitMs >= Math.floor(u.intervalMs / 2), label + "timer armed with " + u.waitMs);
            });
            compare(run.updates, run.records.length, "every update requests one frame");
            verify(run.updates <= run.elapsedMs / intervalMs * (1 + bandHigh) + 1,
                run.updates + " updates in " + run.elapsedMs + " ms are faster than the interval");
            verify(Math.abs(run.frames - run.updates) <= 2, run.frames + " frames, " + run.updates + " updates");
        }

        // The night Whole Earth orbit's intervals at the dark instant (pacing.mjs): with the night sky
        // and of the globe alone, for the time warp.
        function orbitIntervals(timeScale, limits) {
            const camera = Object.assign({ lat: place.lat, lon: place.lon }, Camera.VIEWS.wholeEarth);
            const dark = Sky.exposureAt(camera.lat, camera.lon, darkTime).dark;
            const common = { motion: "orbit", speed: Pacing.DEFAULT_ORBIT_SPEED, pixelWidth: landscape4k.w, pixelHeight: landscape4k.h,
                maxFps: limits ? 1e6 : Pacing.DEFAULT_MAX_FPS, maxIntervalMs: limits ? 1e12 : Pacing.DEFAULT_MAX_INTERVAL_MS,
                timeScale: timeScale };
            return {
                withSky: Pacing.redrawIntervalWithSkyMs(Object.assign({ camera: camera, dark: dark }, common)),
                globe: Pacing.redrawIntervalMs(Object.assign({ zoom: camera.zoom, pitch: camera.pitch }, common))
            };
        }

        // A night orbit (orbitSpeed 0.4, Whole Earth) warped so that its night-sky interval is
        // intervalMs, shown (waitShown); returns { r, intervals, drained }.
        function nightOrbit(intervalMs, props) {
            const timeScale = orbitIntervals(1, true).withSky / intervalMs;
            const intervals = orbitIntervals(timeScale, false);
            const r = create(Object.assign({ view: "wholeEarth", motion: "orbit", orbitSpeed: 0.4, timeScale: timeScale,
                pixelWidth: landscape4k.w, pixelHeight: landscape4k.h }, props));
            const drained = waitShown(r);
            return { r: r, intervals: intervals, drained: drained };
        }

        function noItems(view, label) {
            compare(findChild(view, "skyLabels"), null, label + ": no SkyLabels item");
            compare(findChild(view, "skyNames"), null, label + ": no SkyNames");
            compare(findChild(view, "skyLinesImage"), null, label + ": no line table");
        }

        function initTestCase() {
            console.log("GraphicsInfo: api " + GraphicsInfo.api + ", OpenGL " + GraphicsInfo.majorVersion + "."
                + GraphicsInfo.minorVersion + ", profile " + GraphicsInfo.profile);
            compare(Sky.exposureAt(place.lat, place.lon, darkTime).dark, 1, "deep night at the dark instant");
        }

        // No view of this test made a live-cloud request.
        function cleanupTestCase() {
            compare(JSON.stringify(Clouds.sharedHub.requestLog), "[]", "live-cloud requests were made");
        }

        // --- One layout per update -----------------------------------------------------

        function test_layoutOnlyInUpdates() {
            const o = nightOrbit(targetInterval, { nightSky: true, skyLabels: true });
            const r = o.r, labels = findChild(r.view, "skyLabels");
            verify(Math.abs(r.scheduler.intervalMs - o.intervals.withSky) < 1e-6,
                "the night sky's interval: " + r.scheduler.intervalMs + " against " + o.intervals.withSky);
            const interval = o.intervals.withSky;
            const run = followUpdates(r, labels, period / targetInterval);
            console.log("skylabels pacing: night orbit with the constellations: " + run.updates + " updates, " + run.layouts
                + " layouts, " + run.frames + " frames in " + run.elapsedMs + " ms; interval " + r.scheduler.intervalMs.toFixed(3)
                + " ms, armed waits " + Math.min(...run.records.map(u => u.waitMs)) + " to "
                + Math.max(...run.records.map(u => u.waitMs)) + " ms; drained " + o.drained);
            checkOrbit(run, interval);
            run.records.forEach((u, i) => compare(u.layouts, i + 1, "update " + (i + 1) + ": one layout per update and none between two"));
            compare(run.layouts, run.updates, "no layout after the last update");
        }

        // --- A settled view draws and lays out nothing ---------------------------------

        function test_settledFrozen() {
            const r = create({ view: "wholeEarth", motion: "fixed", timeScale: 0, nightSky: true, skyLabels: true });
            waitShown(r);
            settle(200);
            const labels = findChild(r.view, "skyLabels");
            const layouts = labels.layoutCount, updates = r.scheduler.updateCount;
            compare(countFrames(period), 0, "frames of a settled view");
            compare(labels.layoutCount, layouts, "layouts of a settled view");
            compare(r.scheduler.updateCount, updates, "updates of a settled view");
        }

        // --- Switching the constellations on ---------------------------------------------

        function test_switchOnRedrawsThroughScheduler() {
            const r = create({ view: "wholeEarth", motion: "fixed", timeScale: 0, nightSky: true, skyLabels: false });
            waitShown(r);
            settle(200);
            noItems(r.view, "before the switch");
            const updates = r.scheduler.updateCount;
            r.view.skyLabels = true;
            wait(1500);
            const added = r.scheduler.updateCount - updates;
            console.log("skylabels pacing: switching the constellations on took " + added + " updates");
            verify(added >= 1 && added <= 2, "the switch and the line table becoming ready: " + added + " updates");
            const labels = findChild(r.view, "skyLabels");
            verify(labels !== null && labels.ready, "the constellations are drawn");
            settle(100);
            const after = r.scheduler.updateCount;
            compare(countFrames(period), 0, "frames after the switch");
            compare(r.scheduler.updateCount, after);
        }

        // --- Pause with the constellations on --------------------------------------------

        function test_pausedWithLabels() {
            const o = nightOrbit(300, { nightSky: true, skyLabels: true });
            const r = o.r;
            verify(countFrames(900) >= 2, "the orbit draws before the pause");
            const labels = findChild(r.view, "skyLabels");

            console.log("skylabels pacing: paused with the constellations: drained " + o.drained + " when shown, "
                + pauseAndDrain(r));
            const updates = r.scheduler.updateCount, layouts = labels.layoutCount;
            compare(countFrames(period), 0, "frames while paused");
            compare(r.scheduler.updateCount, updates, "updates while paused");
            compare(labels.layoutCount, layouts, "layouts while paused");

            // Switching the constellations off while paused draws nothing and keeps them until the next update.
            r.view.skyLabels = false;
            compare(countFrames(300), 0, "frames after switching the constellations off while paused");
            verify(findChild(r.view, "skyLabels") !== null, "the constellations stay until the next update");
            compare(r.scheduler.updateCount, updates);

            // The orbit keeps drawing at its short interval after resume, so only the update is compared.
            r.view.pauseRequested = false;
            verify(!r.view.paused);
            compare(r.scheduler.updateCount, updates + 1, "one update on resume");
            // The loader releases the item with a deferred delete.
            tryVerify(() => findChild(r.view, "skyLabels") === null, 1000, "the constellations are gone after the update");
        }

        function test_resumeSettledRedrawsOnce() {
            const r = create({ view: "wholeEarth", motion: "fixed", timeScale: 0, nightSky: true, skyLabels: true });
            waitShown(r);
            settle(200);
            console.log("skylabels pacing: settled resume: drained " + pauseAndDrain(r));
            const updates = r.scheduler.updateCount;
            r.view.skyLabels = false;
            compare(countFrames(300), 0, "frames after switching the constellations off while paused");
            compare(r.scheduler.updateCount, updates);
            frameSpy.clear();
            r.view.pauseRequested = false;
            verify(!r.view.paused);
            compare(r.scheduler.updateCount, updates + 1, "one update on resume");
            wait(1500);
            compare(frameSpy.count, 1, "frames after resume");
            compare(r.scheduler.updateCount, updates + 1);
            compare(findChild(r.view, "skyLabels"), null, "the constellations are gone after the update");
        }

        // --- Nothing of the constellations while off -------------------------------------------

        function test_offNoItems() {
            const o = nightOrbit(targetInterval, { nightSky: true, skyLabels: false });
            const r = o.r;
            noItems(r.view, "before");
            verify(Math.abs(r.scheduler.intervalMs - o.intervals.withSky) < 1e-6,
                "the night sky's interval: " + r.scheduler.intervalMs + " against " + o.intervals.withSky);
            const run = followUpdates(r, null, period / targetInterval);
            console.log("skylabels pacing: night orbit without the constellations: " + run.updates + " updates, " + run.frames
                + " frames in " + run.elapsedMs + " ms; armed waits " + Math.min(...run.records.map(u => u.waitMs)) + " to "
                + Math.max(...run.records.map(u => u.waitMs)) + " ms; drained " + o.drained);
            checkOrbit(run, o.intervals.withSky);
            noItems(r.view, "after");
        }

        function test_nightSkyOffLabelsOn() {
            const timeScale = orbitIntervals(1, true).globe / targetInterval;
            const globe = orbitIntervals(timeScale, false).globe;
            const r = create({ view: "wholeEarth", motion: "orbit", orbitSpeed: 0.4, timeScale: timeScale,
                pixelWidth: landscape4k.w, pixelHeight: landscape4k.h, nightSky: false, skyLabels: true });
            waitShown(r);
            noItems(r.view, "night sky off");
            compare(findChild(r.view, "nightSky"), null, "no night-sky item");
            verify(Math.abs(r.scheduler.intervalMs - globe) < 1e-6, "the globe's interval: " + r.scheduler.intervalMs + " against " + globe);
        }
    }
}
