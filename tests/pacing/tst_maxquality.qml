// SPDX-License-Identifier: MIT
// Headless tests of the "maximum quality" switch through the assembled WallpaperView
// (build/package, see tools/build.sh) under Mesa llvmpipe on Xvfb (tools/pacing-test.sh). The
// configuration is a plain JavaScript object with the cloud mode off:
// - MaximumQuality sets the EarthView's frame-rate cap to 60 (30 when off or absent);
// - a fast orbit then updates at up to 60 per second instead of 30, followed for the updates of 2000 ms
//   however long they take (followUpdates);
// - a camera flight then updates at up to 60 per second instead of 30, on the animation ticks the
//   machine delivers (updatesDue);
// - a still camera's interval and frames are the same with the switch on and off;
// - toggling the switch in a running view changes the cap without a flight.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/pacing.mjs" as Pacing
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/aurora.mjs" as Aurora
import "../../build/package/contents/ui/issorbit.mjs" as OrbitAgent

Item {
    id: root

    width: 192
    height: 108

    TestCase {
        id: testCase

        name: "MaximumQuality"
        when: windowShown

        // Band of tst_flight.qml.
        readonly property real flightBandLow: 0.8
        readonly property real flightBandHigh: 1.15

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        // The animation ticks the machine delivers, with their times: an animation of the test's
        // own, so it also sees the ticks at which the view makes no update.
        FrameAnimation {
            id: tickWatch
            property var times: []
            onTriggered: times.push(Date.now())
        }

        // --- Helpers ------------------------------------------------------------------

        // The live clouds, the Sun's live image, the auroras and the ISS off: no view may reach the live
        // cloud server, NASA's SDO server, NOAA's SWPC server or CelesTrak.
        function config(entries) {
            return Object.assign({ Clouds: "off", SunLiveImage: false, NightSky: false, Auroras: false, Iss: false,
                PlaceChosen: true, PlaceName: "Null Island", PlaceLatitude: 0, PlaceLongitude: 0 }, entries);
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
            // The still camera's interval and frame count are the globe's alone, also at the real
            // clock during a solar eclipse.
            view.solarEclipse = false;
            const scheduler = findChild(view, "redrawScheduler");
            frameSpy.target = view.Window.window;
            tryVerify(() => view.ready, 30000, "the view did not become ready");
            return { wallpaper: wallpaper, view: view, scheduler: scheduler };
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

        // Waits until the scene graph has drawn everything requested so far: requests one more
        // frame and waits for a swap that follows a synchronisation made after the request. A
        // quiet period alone does not show that, because the first frame drawing the decoded maps
        // can keep the render thread busy longer than the period while the GUI thread is blocked
        // in its synchronisation, and that frame's swap then arrives after the period.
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

        // Follows the scheduler for count updates, however long they take: a machine too busy to run the
        // GUI thread in time makes them late, and a count over a fixed real time would measure the
        // machine. Returns each update's interval and armed wait, and the updates, the frames and the
        // real milliseconds they took.
        function followUpdates(r, count) {
            const records = [];
            const updates = r.scheduler.updateCount;
            const onUpdate = () => {
                records.push({ intervalMs: r.scheduler.intervalMs, waitMs: r.scheduler.timerIntervalMs });
            };
            r.scheduler.frameRequested.connect(onUpdate);
            frameSpy.clear();
            const start = Date.now();
            tryVerify(() => records.length >= count, 30000, "the view did not make " + count + " updates");
            r.scheduler.frameRequested.disconnect(onUpdate);
            return { records: records, updates: r.scheduler.updateCount - updates, frames: frameSpy.count,
                elapsedMs: Date.now() - start };
        }

        // The updates of a flight started at startReal (its first update) and lasting durationMs, by
        // the rule of docs/pacing.md "Boost" stepped over the animation ticks delivered: a tick
        // updates once the next update is due, up to 4 ms early; an update late by at most one
        // interval makes the next one due one interval after its own due instant, a later one one
        // interval after itself; the first tick at or after the end lands the flight.
        function updatesDue(ticks, startReal, durationMs, intervalMs) {
            let count = 1;
            let due = startReal + intervalMs;
            for (const t of ticks) {
                if (t < startReal)
                    continue;
                if (t >= startReal + durationMs)
                    return count + 1;
                if (t < due - 4)
                    continue;
                ++count;
                due = (t <= due + intervalMs ? due : t) + intervalMs;
            }
            return count;
        }

        // --- Tests ----------------------------------------------------------------------

        function test_capFollowsTheSwitch() {
            compare(create(config({ MaximumQuality: true })).view.maxFps, 60);
            compare(create(config({ MaximumQuality: false })).view.maxFps, 30);
            compare(create(config({})).view.maxFps, 30, "absent: 30");
            compare(create(config({ MaximumQuality: "true" })).view.maxFps, 30, "only true switches it on");
        }

        function test_orbitFollowsTheCap_data() {
            return [{ tag: "on", on: true, fps: 60 }, { tag: "off", on: false, fps: 30 }];
        }

        function test_orbitFollowsTheCap(data) {
            // A pixel size at which the orbit at 3°/s moves one pixel faster than every 1000/60 ms.
            const size = { w: 11520, h: 6480 };
            const raw = Pacing.redrawIntervalMs({ motion: "orbit", speed: 3, zoom: Camera.VIEWS.wholeEarth.zoom,
                pitch: Camera.VIEWS.wholeEarth.pitch, pixelWidth: size.w, pixelHeight: size.h, maxFps: 1000,
                maxIntervalMs: Pacing.DEFAULT_MAX_INTERVAL_MS });
            verify(raw < 1000 / 60, "raw interval " + raw + " ms is below the 60 fps cap");
            const r = create(config({ MaximumQuality: data.on, Motion: "orbit", OrbitSpeed: 3 }));
            r.view.pixelWidth = size.w;
            r.view.pixelHeight = size.h;
            drainFrames(r.view.Window.window);
            const interval = 1000 / data.fps;
            compare(r.scheduler.intervalMs, interval, "the interval is the cap");
            const run = followUpdates(r, 2 * data.fps);
            const most = run.elapsedMs / interval + 1;
            console.log("maxquality: orbit 3°/s at " + size.w + "x" + size.h + " (raw " + raw.toFixed(1) + " ms), switch "
                + data.tag + ": " + run.updates + " updates and " + run.frames + " frames in " + run.elapsedMs + " ms (cap "
                + data.fps + " fps, at most " + most.toFixed(1) + " updates), armed waits "
                + Math.min(...run.records.map(u => u.waitMs)) + " to " + Math.max(...run.records.map(u => u.waitMs)) + " ms");
            // The rate the scheduler asks for: every update arms the next one with the cap's interval,
            // shortened by the previous firing's lateness.
            run.records.forEach((u, i) => {
                compare(u.intervalMs, interval, "update " + (i + 1) + ": interval");
                verify(u.waitMs <= Math.ceil(interval) && u.waitMs >= Math.floor(interval / 2),
                    "update " + (i + 1) + ": timer armed with " + u.waitMs);
            });
            compare(run.updates, run.records.length, "every update requests one frame");
            verify(run.updates <= most, run.updates + " updates in " + run.elapsedMs + " ms exceed the cap");
            verify(Math.abs(run.frames - run.updates) <= 2, run.frames + " frames, " + run.updates + " updates");
        }

        function test_flightsFollowTheCap_data() {
            return [{ tag: "on", on: true, fps: 60 }, { tag: "off", on: false, fps: 30 }];
        }

        function test_flightsFollowTheCap(data) {
            const r = create(config({ MaximumQuality: data.on }));
            r.view.timeScale = 0;
            settle(200);
            // The flight starts once every frame requested so far has been swapped: a quiet period
            // does not show that no frame is in flight, and a frame in flight keeps the GUI thread
            // blocked in its synchronisation (no scheduler update) during the wall-clock flight's
            // start. The swaps while draining (the requested one, plus any still in flight) are
            // logged.
            frameSpy.clear();
            const drainStart = Date.now();
            drainFrames(r.view.Window.window);
            const drained = frameSpy.count + " frames in " + (Date.now() - drainStart) + " ms";
            tickWatch.times = [];
            tickWatch.running = true;
            const before = r.scheduler.updateCount;
            frameSpy.clear();
            r.wallpaper.configuration = config({ MaximumQuality: data.on, PlaceLongitude: 180 });
            tryVerify(() => r.view.flying, 1000, "the antipodal place change flies");
            const durationMs = r.view.flightDurationMs;
            tryVerify(() => !r.view.flying, durationMs + 3000, "the flight settles");
            const updates = r.scheduler.updateCount - before;
            tickWatch.running = false;
            const due = updatesDue(tickWatch.times, r.scheduler.flightStartReal, durationMs, 1000 / data.fps);
            const atCap = durationMs * data.fps / 1000;
            const least = due * flightBandLow - 1;
            const most = Math.min(due, atCap) * flightBandHigh + 2;
            console.log("maxquality: antipodal flight of " + durationMs.toFixed(0) + " ms, switch " + data.tag + ": "
                + updates + " updates (" + due + " due at " + tickWatch.times.length + " ticks, " + atCap.toFixed(1) + " at "
                + data.fps + " fps), " + frameSpy.count + " frames swapped; drained " + drained);
            verify(updates >= least && updates <= most, updates + " updates outside [" + least.toFixed(1) + ", "
                + most.toFixed(1) + "]");
        }

        function test_stillCameraUnchanged() {
            const intervals = [];
            const frames = [];
            const updates = [];
            const drained = [];
            for (const on of [true, false]) {
                const r = create(config({ MaximumQuality: on, Motion: "fixed" }));
                r.view.pixelWidth = 3840;
                r.view.pixelHeight = 2160;
                settle(500);
                // The window starts once every frame requested so far has been swapped; the swaps
                // while draining (the requested one, plus any still in flight) are logged.
                frameSpy.clear();
                const drainStart = Date.now();
                drainFrames(r.view.Window.window);
                drained.push(frameSpy.count + " frames in " + (Date.now() - drainStart) + " ms");
                intervals.push(r.scheduler.intervalMs);
                const before = r.scheduler.updateCount;
                // When each frame swapped, for the log.
                const times = [];
                const start = Date.now();
                const onFrame = () => times.push(Date.now() - start);
                r.view.Window.window.frameSwapped.connect(onFrame);
                frameSpy.clear();
                wait(2000);
                r.view.Window.window.frameSwapped.disconnect(onFrame);
                if (times.length > 0)
                    console.log("maxquality: still camera, switch " + (on ? "on" : "off") + ": frames at " + times.join(", ") + " ms");
                frames.push(frameSpy.count);
                updates.push(r.scheduler.updateCount - before);
            }
            console.log("maxquality: still camera drained " + drained.join(" / ") + " before the window (on / off)");
            console.log("maxquality: still camera updates in 2000 ms " + updates.join(" / "));
            console.log("maxquality: still camera interval " + intervals.map(i => i.toFixed(1)).join(" / ")
                + " ms, frames in 2000 ms " + frames.join(" / ") + " (on / off)");
            compare(intervals[0], intervals[1], "the same interval with the switch on and off");
            compare(frames[0], 0);
            compare(frames[1], 0);
        }

        function test_toggleWithoutFlight() {
            const r = create(config({ MaximumQuality: false }));
            settle(200);
            compare(r.view.maxFps, 30);
            r.wallpaper.configuration = config({ MaximumQuality: true });
            compare(r.view.maxFps, 60);
            wait(100);
            verify(!r.view.flying, "the switch makes no flight");
            compare(r.view.flightDurationMs, 0);
            r.wallpaper.configuration = config({ MaximumQuality: false });
            compare(r.view.maxFps, 30);
            verify(!r.view.flying);
        }

        // No view of this test made an aurora request or one for the ISS's orbit.
        function cleanupTestCase() {
            compare(JSON.stringify(Aurora.sharedAgent.requestLog), "[]", "aurora requests were made");
            compare(JSON.stringify(OrbitAgent.sharedAgent.requestLog), "[]", "requests for the ISS's orbit were made");
        }
    }
}
