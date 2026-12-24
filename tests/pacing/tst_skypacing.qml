// SPDX-License-Identifier: MIT
// Headless pacing tests of the night sky's term in the redraw interval (the assembled EarthView,
// build/package, see tools/build.sh) under Mesa llvmpipe on Xvfb (tools/pacing-test.sh). Frames
// are counted with a SignalSpy on the window's frameSwapped, as in tests/pacing/tst_pacing.qml:
// pixelWidth and pixelHeight simulate the screen and the time warp makes each computed interval
// 100 ms, counted over 2000 ms. At Prague Castle:
// - the interval per motion mode and view with the night sky on in deep night, against
//   pacing.mjs redrawIntervalWithSkyMs, and which term binds;
// - no extra updates while the view is not dark, nor with the night sky off;
// - switching the night sky on (on the day side) redraws only through the scheduler's updates;
// - zero frames and updates while paused with the night sky on (from a drain after the pause),
//   and one update on resume.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/pacing.mjs" as Pacing
import "../../build/package/contents/ui/astronomy.mjs" as Astronomy
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/sky.mjs" as Sky
import "../../build/package/contents/ui/clouds.mjs" as Clouds

Item {
    id: root

    width: 192
    height: 108

    TestCase {
        id: testCase

        name: "SkyPacing"
        when: windowShown

        // Real observation period of the frame-count cases, milliseconds.
        readonly property int period: 2000
        // Target real interval of the frame-count cases, milliseconds.
        readonly property real targetInterval: 100
        // Band of the frame counts: measured within [expected · (1 − low) − 1,
        // expected · (1 + high) + 1].
        readonly property real bandLow: 0.2
        readonly property real bandHigh: 0.1
        // Prague Castle, a deep-night instant and a day instant there.
        readonly property var place: ({ lat: 50.09, lon: 14.40 })
        readonly property real darkTime: Date.parse("2024-12-21T23:00:00Z")
        readonly property real dayTime: Date.parse("2024-06-20T11:00:00Z")
        readonly property real sunOffset: 180
        readonly property var landscape4k: ({ name: "3840x2160", w: 3840, h: 2160 })
        readonly property var portrait4k: ({ name: "2160x3840", w: 2160, h: 3840 })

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
                cloudMode: "off", lat: place.lat, lon: place.lon, sunOffset: sunOffset,
                dayMap: fixture("grey.png"), nightMap: fixture("night-black.png"), normalSpecularMap: fixture("flat.png") }, props));
            verify(view, "EarthView could not be instantiated");
            const scheduler = findChild(view, "redrawScheduler");
            verify(scheduler, "RedrawScheduler 'redrawScheduler' not found");
            return { view: view, scheduler: scheduler };
        }

        // Waits until the view shows the globe (and, with the night sky on, the stars and a settled
        // Milky Way map: not loading and, once loaded, shown by an update) and has swapped every frame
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
        // frame while the first frame drawing the decoded maps (and the stars) is still in flight:
        // on a loaded host that frame can hold the render thread for seconds while the GUI thread's
        // next sync blocks behind it, so a window started then counts too few updates and frames.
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

        function inBand(count, expected) {
            return count >= expected * (1 - bandLow) - 1 && count <= expected * (1 + bandHigh) + 1;
        }

        function wrap180(a) {
            return ((a % 360) + 540) % 360 - 180;
        }

        // The view's target camera at the place at the instant t (the scheduler's targetAt for the
        // first update): the place's latitude, the motion's longitude and the view's parameters.
        function targetCamera(viewId, motion, t) {
            const lon = motion === "sun" ? wrap180(Astronomy.subsolarOfDate(t).lon + sunOffset) : place.lon;
            return Object.assign({ lat: place.lat, lon: lon }, Camera.VIEWS[viewId]);
        }

        function intervals(viewId, motion, res, t, timeScale, limits) {
            const camera = targetCamera(viewId, motion, t);
            const dark = Sky.exposureAt(camera.lat, camera.lon, t).dark;
            const maxFps = limits ? 1e6 : Pacing.DEFAULT_MAX_FPS, maxIntervalMs = limits ? 1e12 : Pacing.DEFAULT_MAX_INTERVAL_MS;
            const common = { motion: motion, speed: Pacing.DEFAULT_ORBIT_SPEED, pixelWidth: res.w, pixelHeight: res.h,
                maxFps: maxFps, maxIntervalMs: maxIntervalMs, timeScale: timeScale };
            return {
                dark: dark,
                withSky: Pacing.redrawIntervalWithSkyMs(Object.assign({ camera: camera, dark: dark }, common)),
                globe: Pacing.redrawIntervalMs(Object.assign({ zoom: camera.zoom, pitch: camera.pitch }, common))
            };
        }

        function initTestCase() {
            console.log("GraphicsInfo: api " + GraphicsInfo.api + ", OpenGL " + GraphicsInfo.majorVersion + "."
                + GraphicsInfo.minorVersion + ", profile " + GraphicsInfo.profile);
            compare(Sky.exposureAt(place.lat, place.lon, darkTime).dark, 1, "deep night at the dark instant");
            compare(Sky.exposureAt(place.lat, place.lon, dayTime).dark, 0, "day at the day instant");
        }

        // No view of this test made a live-cloud request.
        function cleanupTestCase() {
            compare(JSON.stringify(Clouds.sharedHub.requestLog), "[]", "live-cloud requests were made");
        }

        // --- The interval with the sky term, per motion mode and view --------------------

        function test_skyInterval_data() {
            const rows = [];
            const views = Object.keys(Camera.VIEWS).filter(v => v !== "sideViewMirrored");
            // Rows whose sky term binds (the globe's interval is longer).
            const skyBound = ["fixed-wholeEarth", "fixed-closeUp", "fixed-sideView", "fixed-farOut", "orbit-wholeEarth"];
            const add = (motion, viewId) => {
                for (const res of [landscape4k, portrait4k])
                    rows.push({ tag: motion + "-" + viewId + "-" + res.name, motion: motion, viewId: viewId, res: res,
                        skyBound: skyBound.indexOf(motion + "-" + viewId) >= 0 });
            };
            for (const viewId of views)
                add("fixed", viewId);
            add("orbit", "wholeEarth");
            add("orbit", "horizon");
            add("sun", "wholeEarth");
            return rows;
        }

        function test_skyInterval(data) {
            // The unclamped real-time interval, then the warp that makes it targetInterval.
            const raw = intervals(data.viewId, data.motion, data.res, darkTime, 1, true);
            verify(raw.dark > Pacing.SKY_PACING.darkAbove, "the view is dark: " + raw.dark);
            const timeScale = raw.withSky / targetInterval;
            const warped = intervals(data.viewId, data.motion, data.res, darkTime, timeScale, false);
            verify(Math.abs(warped.withSky - targetInterval) < 1e-6, "neither clamp binds: " + warped.withSky);
            if (data.skyBound)
                verify(warped.globe > 105, "the sky term binds: globe interval " + warped.globe);

            const r = create({ view: data.viewId, motion: data.motion, timeScale: timeScale, clockStart: darkTime,
                pixelWidth: data.res.w, pixelHeight: data.res.h, nightSky: true });
            const drained = waitShown(r);
            verify(Math.abs(r.scheduler.intervalMs - targetInterval) < 1e-6, "scheduler interval " + r.scheduler.intervalMs);
            const count = countFrames(period);
            const expected = period / targetInterval;
            const measuredFpm = count / (period * timeScale / 60000);
            console.log("skypacing " + data.tag + ": " + (raw.globe > raw.withSky ? "sky" : "globe") + " term binds; computed "
                + Pacing.framesPerMinute(raw.withSky).toFixed(3) + " fpm (globe alone "
                + Pacing.framesPerMinute(raw.globe).toFixed(3) + "), measured " + measuredFpm.toFixed(3) + " fpm ("
                + count + " frames in " + period + " ms at time warp " + timeScale.toFixed(3) + ", expected " + expected.toFixed(1)
                + "); drained " + drained);
            verify(inBand(count, expected), count + " frames, expected " + expected.toFixed(1));
        }

        // --- No extra updates while not dark, nor with the night sky off -----------------

        function test_globeIntervalOnly_data() {
            return [
                { tag: "day-fixed", motion: "fixed", t: dayTime, nightSky: true },
                { tag: "day-orbit", motion: "orbit", t: dayTime, nightSky: true },
                { tag: "off-fixed", motion: "fixed", t: darkTime, nightSky: false },
                { tag: "off-orbit", motion: "orbit", t: darkTime, nightSky: false }
            ];
        }

        function test_globeIntervalOnly(data) {
            const raw = intervals("wholeEarth", data.motion, landscape4k, data.t, 1, true);
            const timeScale = raw.globe / targetInterval;
            const globe = intervals("wholeEarth", data.motion, landscape4k, data.t, timeScale, false).globe;
            const r = create({ view: "wholeEarth", motion: data.motion, timeScale: timeScale, clockStart: data.t,
                pixelWidth: landscape4k.w, pixelHeight: landscape4k.h, nightSky: data.nightSky });
            const drained = waitShown(r);
            verify(Math.abs(r.scheduler.intervalMs - globe) < 1e-6, "the globe's interval: " + r.scheduler.intervalMs
                + " against " + globe);
            if (data.nightSky)
                verify(findChild(r.view, "nightSky").ready, "the stars are drawn");
            else
                compare(findChild(r.view, "nightSky"), null, "no night-sky item with the night sky off");
            const count = countFrames(period);
            const expected = period / globe;
            console.log("skypacing " + data.tag + ": dark " + raw.dark.toFixed(3) + "; interval " + r.scheduler.intervalMs.toFixed(3)
                + " ms, " + count + " frames in " + period + " ms (expected " + expected.toFixed(1) + "); drained " + drained);
            verify(inBand(count, expected), count + " frames, expected " + expected.toFixed(1));
        }

        // --- Switching the night sky on --------------------------------------------------

        // On the day side, so that only the star table loads: the Milky Way map's load after the
        // first dark update is tested in tests/pacing/tst_milkyway.qml.
        function test_switchOnRedrawsThroughScheduler() {
            const r = create({ view: "wholeEarth", motion: "fixed", timeScale: 0, clockStart: dayTime, nightSky: false });
            waitShown(r);
            settle(200);
            const updates = r.scheduler.updateCount;
            r.view.nightSky = true;
            wait(1500);
            compare(r.scheduler.updateCount, updates + 2, "one update for the switch and one when the star table is ready");
            verify(findChild(r.view, "nightSky") !== null && findChild(r.view, "nightSky").ready, "the stars are drawn");
            settle(100);
            compare(countFrames(period), 0, "frames after the switch");
            compare(r.scheduler.updateCount, updates + 2);
        }

        // --- Pause with the night sky on -------------------------------------------------

        function test_pausedWithNightSky() {
            // A night orbit whose sky interval is 300 ms; its globe interval is far longer.
            const raw = intervals("wholeEarth", "orbit", landscape4k, darkTime, 1, true);
            const timeScale = raw.withSky / 300;
            const globe = intervals("wholeEarth", "orbit", landscape4k, darkTime, timeScale, false).globe;
            verify(globe > 1500, "the globe interval exceeds the resume window: " + globe);
            const r = create({ view: "wholeEarth", motion: "orbit", timeScale: timeScale, clockStart: darkTime,
                pixelWidth: landscape4k.w, pixelHeight: landscape4k.h, nightSky: true });
            const drained = waitShown(r);
            verify(countFrames(900) >= 2, "the orbit draws before the pause");

            r.view.pauseRequested = true;
            verify(r.view.paused);
            // The frame of the last update before the pause is still to be drawn, and on a loaded
            // host it can take longer than any fixed wait: the zero-frame window starts once every
            // frame requested so far has been swapped.
            frameSpy.clear();
            const drainStart = Date.now();
            drainFrames(r.view.Window.window);
            console.log("skypacing: paused with the night sky: drained " + drained + " when shown, "
                + frameSpy.count + " frames in " + (Date.now() - drainStart) + " ms after the pause");
            const updates = r.scheduler.updateCount;
            compare(countFrames(period), 0, "frames while paused");
            compare(r.scheduler.updateCount, updates, "updates while paused");
            verify(!r.scheduler.timerRunning, "timer stopped");
            verify(!r.scheduler.boosting, "no boost");

            // Switching the night sky off while paused draws nothing and keeps the items until the next update.
            r.view.nightSky = false;
            compare(countFrames(300), 0, "frames after switching the night sky off while paused");
            verify(findChild(r.view, "nightSky") !== null, "the night-sky item stays until the next update");
            compare(r.scheduler.updateCount, updates);

            frameSpy.clear();
            r.view.pauseRequested = false;
            verify(!r.view.paused);
            compare(r.scheduler.updateCount, updates + 1, "one update on resume");
            wait(1500);
            compare(frameSpy.count, 1, "frames after resume");
            compare(r.scheduler.updateCount, updates + 1);
            compare(findChild(r.view, "nightSky"), null, "the night-sky item is gone after the update");
            verify(Math.abs(r.scheduler.intervalMs - globe) < 1e-6, "the globe's interval: " + r.scheduler.intervalMs);
        }
    }
}
