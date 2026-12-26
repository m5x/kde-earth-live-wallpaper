// SPDX-License-Identifier: MIT
// Headless pacing tests of the assembled EarthView (build/package, see tools/build.sh)
// under Mesa llvmpipe on Xvfb (tools/pacing-test.sh, which also generates the fixtures
// in build/pacing/fixtures/). Frames are counted with a SignalSpy
// on the window's frameSwapped, i.e. frames the scene graph actually rendered; the debug frame
// counter's case counts them with a Connections, as the counter does.
// - frame counts per motion mode at four screen sizes (time warp makes each computed
//   interval about 100 ms), the frame-rate cap (30 and 60, followed for the updates of 2000 ms however
//   long they take) and the maximum interval;
// - pause: zero frames while paused, exactly one redraw on resume (each window after a pause
//   starts once drainFrames has seen every frame requested so far swapped), the instant shown
//   after a pause, the orbit after a pause, pause through visibility and window state;
// - boost, one update and its one frame, however long that takes, when a texture finishes loading (an
//   ordinary picture or a packed pyramid), none and no globe when one arrives while paused, a second
//   view with cached maps, the default motion and the debug frame counter.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/pacing.mjs" as Pacing
import "../../build/package/contents/ui/astronomy.mjs" as Astronomy
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/clouds.mjs" as Clouds

Item {
    id: root

    width: 192
    height: 108

    TestCase {
        id: testCase

        name: "Pacing"
        when: windowShown

        // Real observation period of the frame-count cases, milliseconds.
        readonly property int period: 2000
        // Target real interval of the frame-count cases, milliseconds.
        readonly property real targetInterval: 100
        // Band of the frame counts: measured within [expected · (1 − low) − 1,
        // expected · (1 + high) + 1].
        readonly property real bandLow: 0.2
        readonly property real bandHigh: 0.1
        // Pixel classes (max channel, 0–255) as in the render tests.
        readonly property int litMin: 40
        readonly property int darkMax: 16

        // Frames frameWatch received since the frame-counter case reset it; the count and the
        // time when the counter logged its period (framesAtLog -1 before the log).
        property int framesSeen: 0
        property int framesAtLog: -1
        property real logAtMs: 0

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        // The frame-counter case's reference count, delivered through the same QML path as the
        // counter's: a SignalSpy gets the render thread's frameSwapped through a separate queued
        // connection, so it can count a frame swapped before the counter's period began.
        Connections {
            id: frameWatch
            target: null
            function onFrameSwapped() {
                testCase.framesSeen += 1;
            }
        }

        Connections {
            id: logWatch
            target: null
            function onFramesPerMinuteChanged() {
                testCase.framesAtLog = testCase.framesSeen;
                testCase.logAtMs = Date.now();
            }
        }

        // --- Helpers ------------------------------------------------------------------

        function resolutions() {
            return [
                { name: "1920x1080", w: 1920, h: 1080 },
                { name: "2560x1440", w: 2560, h: 1440 },
                { name: "3840x2160", w: 3840, h: 2160 },
                { name: "2160x3840", w: 2160, h: 3840 }
            ];
        }

        // Creates an EarthView with the given properties in parentItem (default: the
        // test root), waits until it shows the globe and has rendered, and returns
        // { view, scheduler }.
        function create(props, parentItem) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const parent = parentItem ? parentItem : root;
            // Clouds, the night sky and the solar eclipse off: the frame counts are those of the
            // globe alone, also at the real clock during an eclipse, and no view can reach a
            // live-cloud server.
            const view = createTemporaryObject(component, parent,
                Object.assign({ width: parent.width, height: parent.height, cloudMode: "off", nightSky: false, solarEclipse: false }, props));
            verify(view, "EarthView could not be instantiated");
            const scheduler = findChild(view, "redrawScheduler");
            verify(scheduler, "RedrawScheduler 'redrawScheduler' not found");
            return { view: view, scheduler: scheduler };
        }

        // The three texture images of an EarthView, by the key a maps object uses.
        readonly property var mapImages: ({ day: "dayMapImage", night: "nightMapImage", normalSpecular: "normalSpecularImage" })

        function fixture(name) {
            return Qt.resolvedUrl("../../build/pacing/fixtures/" + name).toString();
        }

        // Waits until the view shows the globe with its textures (any of { day, night,
        // normalSpecular } in maps replaced by fixtures) and has swapped every frame requested so far
        // (drainFrames): the first one compiles the globe's shader, which can take many seconds on a
        // loaded host.
        function waitShown(r, maps) {
            frameSpy.target = r.view.Window.window;
            verify(frameSpy.valid, "the window does not expose frameSwapped");
            const images = [];
            for (const key in mapImages) {
                const image = findChild(r.view, mapImages[key]);
                verify(image, "Image '" + mapImages[key] + "' not found");
                if (maps && maps[key])
                    image.source = maps[key];
                images.push({ image: image, source: maps && maps[key] ? maps[key] : image.source.toString() });
            }
            tryVerify(() => images.every(e => e.image.status === Image.Ready && e.image.source.toString() === e.source) && r.view.ready,
                30000, "the view did not become ready");
            const effect = findChild(r.view, "earthEffect");
            verify(effect.status !== ShaderEffect.Error, "shader error: " + effect.log);
            drainFrames(r.view.Window.window);
        }

        // Waits until no frame has been swapped for quietMs (frames requested while loading
        // have arrived); for views whose next scheduled redraw is far away.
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

        // Waits until the scene graph has drawn everything requested so far: requests one more
        // frame and waits for a swap that follows a synchronisation made after the request. A
        // fixed wait alone does not show that, because the frame of the last update before a
        // pause, or the frame removing a hidden view from the scene, can keep the GUI thread busy
        // in its polish and synchronisation longer than any fixed wait on a loaded host, and that
        // frame's swap then arrives after the wait.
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

        // Follows a running view, drained before, for count scheduler updates, however long they take.
        // Returns the updates recorded (in each one's frameRequested: the interval in effect and the wait
        // armed before it) and, over the whole window, the updates and frames counted and the real time
        // that passed. The last update's frame may still be in flight at the end.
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

        function inBand(count, expected) {
            return count >= expected * (1 - bandLow) - 1 && count <= expected * (1 + bandHigh) + 1;
        }

        function wholeEarthInterval(motion, res, extra) {
            return Pacing.redrawIntervalMs(Object.assign({
                motion: motion,
                speed: Pacing.DEFAULT_ORBIT_SPEED,
                zoom: Camera.VIEWS.wholeEarth.zoom,
                pitch: Camera.VIEWS.wholeEarth.pitch,
                pixelWidth: res.w,
                pixelHeight: res.h,
                maxFps: Pacing.DEFAULT_MAX_FPS,
                maxIntervalMs: Pacing.DEFAULT_MAX_INTERVAL_MS,
                timeScale: 1
            }, extra || {}));
        }

        function wrap180(a) {
            return ((a % 360) + 540) % 360 - 180;
        }

        // An instant near start (ms) at which the sub-solar longitude is lon.
        function solarNoonAt(lon, start) {
            let t = start;
            for (let i = 0; i < 4; ++i)
                t += wrap180(Astronomy.subsolarOfDate(t).lon - lon) / 360 * 86400000;
            return t;
        }

        function maxChannelAt(view, lat, lon) {
            const s = Camera.latLonToScreen(lat, lon, view.cameraParams, view.width, view.height);
            const img = grabImage(view);
            const x = Math.floor(s.x), y = Math.floor(s.y);
            return Math.max(img.red(x, y), img.green(x, y), img.blue(x, y));
        }

        function initTestCase() {
            console.log("GraphicsInfo: api " + GraphicsInfo.api + ", OpenGL " + GraphicsInfo.majorVersion + "."
                + GraphicsInfo.minorVersion + ", profile " + GraphicsInfo.profile);
        }

        // No view of this test made a live-cloud request.
        function cleanupTestCase() {
            compare(JSON.stringify(Clouds.sharedHub.requestLog), "[]", "live-cloud requests were made");
        }

        // --- Frame counts per motion mode and resolution ------------------------------

        function test_frameCount_data() {
            const rows = [];
            for (const motion of ["orbit", "fixed", "sun"])
                for (const res of resolutions())
                    rows.push({ tag: motion + "-" + res.name, motion: motion, res: res });
            return rows;
        }

        function test_frameCount(data) {
            // The unclamped real-time interval, then the warp that makes it targetInterval.
            const raw = wholeEarthInterval(data.motion, data.res, { maxFps: 1e6, maxIntervalMs: 1e12 });
            const timeScale = raw / targetInterval;
            const interval = wholeEarthInterval(data.motion, data.res, { timeScale: timeScale });
            verify(Math.abs(interval - targetInterval) < 1e-6, "neither clamp binds: " + interval);

            const r = create({ view: "wholeEarth", motion: data.motion, timeScale: timeScale,
                pixelWidth: data.res.w, pixelHeight: data.res.h });
            waitShown(r);
            verify(Math.abs(r.scheduler.intervalMs - interval) < 1e-6, "scheduler interval " + r.scheduler.intervalMs);
            // Armed with the interval, shortened by the previous firing's lateness.
            verify(r.scheduler.timerIntervalMs <= Math.ceil(interval) && r.scheduler.timerIntervalMs >= Math.floor(interval / 2),
                "timer armed with " + r.scheduler.timerIntervalMs);

            const count = countFrames(period);
            const expected = period / interval;
            const measuredFpm = count / (period * timeScale / 60000);
            const computedFpm = Pacing.framesPerMinute(raw);
            console.log("pacing " + data.motion + " " + data.res.name + ": computed " + computedFpm.toFixed(3)
                + " fpm (" + raw.toFixed(1) + " ms), measured " + measuredFpm.toFixed(3) + " fpm ("
                + count + " frames in " + period + " ms at time warp " + timeScale.toFixed(2) + ", expected "
                + expected.toFixed(1) + ")");
            verify(inBand(count, expected), count + " frames, expected " + expected.toFixed(1));
        }

        // --- Limits ---------------------------------------------------------------------

        function test_upperBound_data() {
            // 3 °/s at 3840×2160 moves about 35 px/s (above 30 fps); 6 °/s about 70 px/s
            // (above 60 fps).
            return [
                { tag: "maxFps30", maxFps: 30, speed: 3 },
                { tag: "maxFps60", maxFps: 60, speed: 6 }
            ];
        }

        function test_upperBound(data) {
            const r = create({ view: "wholeEarth", motion: "orbit", orbitSpeed: data.speed, maxFps: data.maxFps,
                pixelWidth: 3840, pixelHeight: 2160 });
            waitShown(r);
            compare(r.scheduler.intervalMs, 1000 / data.maxFps);
            const interval = 1000 / data.maxFps;
            const run = followUpdates(r, period / interval);
            const most = run.elapsedMs / interval + 1;
            console.log("pacing cap " + data.maxFps + " fps: " + run.updates + " updates, " + run.frames + " frames in "
                + run.elapsedMs + " ms (at most " + most.toFixed(1) + " updates), armed waits "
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
            // Qt Quick serves every update with a frame of its own, also a late one at 60 fps.
            verify(Math.abs(run.frames - run.updates) <= 2, run.frames + " frames, " + run.updates + " updates");
        }

        function test_maximumInterval() {
            const frozen = create({ view: "wholeEarth", motion: "orbit", timeScale: 0 });
            waitShown(frozen);
            compare(frozen.scheduler.intervalMs, 60000);
            verify(frozen.scheduler.timerRunning);
            compare(frozen.scheduler.timerIntervalMs, 60000);
            frozen.view.destroy();

            const farOut = create({ view: "farOut", motion: "fixed" });
            waitShown(farOut);
            compare(farOut.scheduler.intervalMs, 60000);
            farOut.view.destroy();

            const short = create({ view: "wholeEarth", motion: "fixed", timeScale: 0, maxIntervalMs: 300 });
            waitShown(short);
            verify(short.scheduler.timerIntervalMs <= 300 && short.scheduler.timerIntervalMs >= 150,
                "timer armed with " + short.scheduler.timerIntervalMs);
            const count = countFrames(period);
            const expected = period / 300;
            console.log("pacing maximum interval 300 ms: " + count + " frames in " + period + " ms");
            verify(inBand(count, expected), count + " frames, expected " + expected.toFixed(1));
        }

        // --- Pause --------------------------------------------------------------------

        // An orbit whose interval is 100 ms (about 20 frames in the period when running).
        function runningOrbit(extra) {
            const res = { w: 1920, h: 1080 };
            const raw = wholeEarthInterval("orbit", res, { maxFps: 1e6, maxIntervalMs: 1e12 });
            return create(Object.assign({ view: "wholeEarth", motion: "orbit", timeScale: raw / targetInterval,
                pixelWidth: res.w, pixelHeight: res.h }, extra || {}));
        }

        function test_pauseRequestedRendersNothing() {
            const r = runningOrbit();
            waitShown(r);
            verify(countFrames(500) >= 3, "the orbit draws before the pause");
            r.view.pauseRequested = true;
            verify(r.view.paused);
            compare(r.view.pauseReasons, ["requested"]);
            const timeAtPause = r.view.time.getTime();
            // The frame of the last update before the pause can take longer than any fixed wait
            // on a loaded host; the window starts once every frame requested so far has been swapped.
            frameSpy.clear();
            const drainStart = Date.now();
            drainFrames(r.view.Window.window);
            console.log("pacing: paused (requested): drained " + frameSpy.count + " frames in "
                + (Date.now() - drainStart) + " ms");
            compare(countFrames(period), 0, "frames while paused");
            verify(!r.scheduler.timerRunning, "timer stopped");
            verify(!r.scheduler.boosting, "no boost");
            compare(r.view.time.getTime(), timeAtPause, "time input unchanged while paused");
            // Settings changed while paused do not wake the view either.
            r.view.zoom = 0.7;
            compare(countFrames(300), 0, "frames after a setting change while paused");
            verify(!r.scheduler.timerRunning);
        }

        function test_hiddenItemPauses() {
            const r = runningOrbit();
            waitShown(r);
            r.view.visible = false;
            verify(r.view.paused);
            compare(r.view.pauseReasons, ["item-hidden"]);
            verify(!r.scheduler.timerRunning);
            // The frame removing the view from the scene is still to be drawn and can take longer
            // than any fixed wait on a loaded host; the window starts once every frame requested so
            // far has been swapped.
            frameSpy.clear();
            const drainStart = Date.now();
            drainFrames(r.view.Window.window);
            console.log("pacing: hidden item: drained " + frameSpy.count + " frames in "
                + (Date.now() - drainStart) + " ms");
            compare(countFrames(period), 0, "frames while hidden");
            verify(!r.scheduler.timerRunning);
            verify(!r.scheduler.boosting);
        }

        function test_hiddenWindowPauses() {
            const window = Qt.createQmlObject("import QtQuick; Window { width: 96; height: 54 }", root, "pacingWindow");
            verify(window);
            const r = create({ view: "wholeEarth", motion: "orbit", orbitSpeed: 3, width: 96, height: 54 }, window.contentItem);
            verify(r.view.paused, "a view in a hidden window is paused");
            verify(r.view.pauseReasons.indexOf("window-hidden") >= 0, "reasons " + r.view.pauseReasons);
            verify(!r.scheduler.timerRunning);
            compare(r.scheduler.updateCount, 0, "no update while the window was hidden");

            window.show();
            tryVerify(() => !r.view.paused, 5000, "showing the window resumes the view");
            tryVerify(() => r.view.ready, 30000);
            verify(r.scheduler.timerRunning);

            window.showMinimized();
            wait(500);
            console.log("pacing: window visibility after showMinimized() on Xvfb: " + window.visibility
                + " (Minimized = " + Window.Minimized + "), paused " + r.view.paused);
            if (window.visibility === Window.Minimized) {
                verify(r.view.paused);
                verify(r.view.pauseReasons.indexOf("window-minimized") >= 0);
                verify(!r.scheduler.timerRunning);
            }

            window.hide();
            tryVerify(() => r.view.paused, 5000);
            verify(!r.scheduler.timerRunning);
            r.view.destroy();
            window.destroy();
        }

        function test_resumeRedrawsOnce_data() {
            return [{ tag: "pauseRequested" }, { tag: "visible" }];
        }

        function test_resumeRedrawsOnce(data) {
            // Fixed motion in real time: the next scheduled redraw is far beyond the window.
            const r = create({ view: "wholeEarth", motion: "fixed" });
            waitShown(r);
            verify(r.scheduler.intervalMs > 5000);
            settle(200);
            if (data.tag === "visible")
                r.view.visible = false;
            else
                r.view.pauseRequested = true;
            verify(r.view.paused);
            // A frame requested before the pause can take longer than any fixed wait on a loaded
            // host; the resume window starts once every frame requested so far has been swapped.
            frameSpy.clear();
            const drainStart = Date.now();
            drainFrames(r.view.Window.window);
            console.log("pacing: resume (" + data.tag + "): drained " + frameSpy.count + " frames in "
                + (Date.now() - drainStart) + " ms after the pause");
            const updatesBefore = r.scheduler.updateCount;
            frameSpy.clear();
            const before = Date.now();
            if (data.tag === "visible")
                r.view.visible = true;
            else
                r.view.pauseRequested = false;
            const after = Date.now();
            verify(!r.view.paused);
            compare(r.scheduler.updateCount, updatesBefore + 1, "one synchronous update on resume");
            const shown = r.view.time.getTime();
            verify(shown >= before && shown <= after, "time shown " + shown + " not in [" + before + ", " + after + "]");
            wait(1500);
            compare(frameSpy.count, 1, "frames after resume");
            compare(r.scheduler.updateCount, updatesBefore + 1);
            verify(r.scheduler.timerRunning);
        }

        function test_timeAfterPause() {
            // A place on the equator at local solar noon at the March equinox, on the uniform
            // grey fixture day map without city lights or water (lit and dark classes as in
            // the render tests); 2 s of real time are 12 h. The clock stands still while a picture is
            // read, because a frame can take hours of that time on a loaded host.
            const place = { lat: 0, lon: 20 };
            const noon = solarNoonAt(place.lon, Date.UTC(2024, 2, 20, 12, 0, 0));
            const timeScale = 12 * 3600 / 2;
            const r = create({ view: "wholeEarth", motion: "fixed", lat: place.lat, lon: place.lon, clockStart: noon - 86400000,
                timeScale: 0 });
            waitShown(r, { day: fixture("grey.png"), night: fixture("night-black.png"), normalSpecular: fixture("flat.png") });
            r.view.clockStart = noon;
            tryVerify(() => r.scheduler.timeMs === noon, 5000, "the view did not show noon");
            const litValue = maxChannelAt(r.view, place.lat, place.lon);
            verify(litValue >= litMin, "the place is lit at noon: " + litValue);

            // The clock runs from here on; the pause comes in the same turn.
            r.view.timeScale = timeScale;
            r.view.pauseRequested = true;
            const pauseFrom = Date.now();
            const pausedAt = r.scheduler.now();
            const pauseTo = Date.now();
            wait(2000);
            compare(countFrames(10), 0);
            compare(r.scheduler.timeMs, noon, "the instant shown stands still while paused");
            const resumeFrom = Date.now();
            r.view.pauseRequested = false;
            const resumeTo = Date.now();
            const shown = r.scheduler.timeMs;
            r.view.timeScale = 0;
            // The instant shown follows the clock (about +12 h), not the pause start: it is the clock's at
            // some moment of the resume, however long that turn took (1 ms for rounding).
            const least = pausedAt + (resumeFrom - pauseTo) * timeScale - 1;
            const most = pausedAt + (resumeTo - pauseFrom) * timeScale + 1;
            verify(shown >= least && shown <= most, "shown " + new Date(shown).toISOString() + ", expected "
                + new Date(least).toISOString() + " to " + new Date(most).toISOString());
            verify(shown - pausedAt > 10 * 3600 * 1000, "more than 10 h passed while paused");
            drainFrames(r.view.Window.window);
            const darkValue = maxChannelAt(r.view, place.lat, place.lon);
            console.log("pacing: place at noon " + litValue + ", after the pause (" + ((shown - pausedAt) / 3600000).toFixed(2)
                + " h later) " + darkValue);
            verify(darkValue <= darkMax, "the place is dark after the pause: " + darkValue);
        }

        function test_orbitAfterPause() {
            const r = runningOrbit();
            waitShown(r);
            r.view.pauseRequested = true;
            const pausedAt = r.view.time.getTime();
            wait(1000);
            r.view.pauseRequested = false;
            // The scheduler's instant (r.view.time is a date, rounded to whole milliseconds).
            const t = r.scheduler.timeMs;
            verify(t - pausedAt > 900 * r.view.timeScale, "the clock ran while paused");
            const expected = Pacing.cameraLonAt({
                motion: "orbit",
                placeLon: r.view.lon,
                timeMs: t,
                orbitOriginMs: r.scheduler.orbitOriginMs,
                orbitBaseLon: r.scheduler.orbitBaseLon,
                speed: r.view.orbitSpeed,
                subsolarLon: 0,
                sunOffset: 0
            });
            verify(Math.abs(wrap180(r.view.cameraParams.lon - expected)) < 1e-9,
                "camera lon " + r.view.cameraParams.lon + ", expected " + expected);
            // The orbit moved by speed × elapsed simulated time since its origin.
            const direct = wrap180(r.view.lon + r.view.orbitSpeed * (t - r.scheduler.orbitOriginMs) / 1000);
            verify(Math.abs(wrap180(r.view.cameraParams.lon - direct)) < 1e-9);
        }

        // --- Boost ----------------------------------------------------------------------

        function test_boost() {
            const r = create({ view: "wholeEarth", motion: "fixed" });
            waitShown(r);
            verify(r.scheduler.intervalMs > 5000);
            settle(200);

            const updates0 = r.scheduler.updateCount;
            r.view.boost(0);
            compare(countFrames(500), 1, "boost(0) renders one frame");
            compare(r.scheduler.updateCount, updates0 + 1);
            verify(r.scheduler.timerRunning);
            verify(!r.scheduler.boosting);

            frameSpy.clear();
            const updates1 = r.scheduler.updateCount;
            r.view.boost(400);
            verify(r.scheduler.boosting);
            verify(!r.scheduler.timerRunning, "the timer waits while the boost drives the updates");
            tryVerify(() => !r.scheduler.boosting, 2000, "the boost ends");
            const frames = frameSpy.count, updates = r.scheduler.updateCount - updates1;
            console.log("pacing boost 400 ms: " + updates + " updates, " + frames + " frames");
            verify(updates >= 2, "the boost redraws repeatedly");
            // Scheduler updates follow maxFps. Rendered frames follow the render loop's
            // animation ticks while the FrameAnimation runs (docs/pacing.md), so they are
            // only logged.
            verify(updates <= 0.4 * r.view.maxFps + 2, updates + " updates exceed the frame-rate cap");
            verify(r.scheduler.timerRunning, "the single-shot timer takes over after the boost");
            wait(100); // the frame of the last animation tick may still swap
            compare(countFrames(500), 0, "nothing after the boost");

            // A change that does not move the camera's target (camera target changes fly,
            // tst_flight.qml).
            r.view.maxIntervalMs = 50000;
            compare(countFrames(300), 1, "a frame-rate limit change renders one frame");
            r.view.pixelHeight = 2000;
            compare(countFrames(300), 1, "a size change renders one frame");
        }

        // A texture that finishes loading requests exactly one redraw through the scheduler, which draws
        // exactly one frame.
        // Rows: the night map changed from the shipped pyramid to an ordinary picture and to another pyramid,
        // and the day map from an ordinary picture to a pyramid. Every new map is loaded by its row only, so
        // it is not in Qt's pixmap cache and loads asynchronously.
        function test_textureLoadRedraws_data() {
            return [
                { tag: "pyramid-to-picture", image: "nightMapImage", props: {}, map: "night-swap.png" },
                { tag: "pyramid-to-pyramid", image: "nightMapImage", props: {}, map: "night-swap.ktx" },
                { tag: "picture-to-pyramid", image: "dayMapImage", props: { dayMap: fixture("grey.png") }, map: "day-swap.ktx" }
            ];
        }

        function test_textureLoadRedraws(data) {
            // Fixed motion in real time: the next scheduled redraw is far beyond the window.
            const r = create(Object.assign({ view: "wholeEarth", motion: "fixed" }, data.props));
            waitShown(r);
            verify(r.scheduler.intervalMs > 5000);
            settle(200);
            const image = findChild(r.view, data.image);
            const window = r.view.Window.window;
            const updatesBefore = r.scheduler.updateCount;
            // The frames that serve the map's update: a synchronisation and a swap delivered after it.
            // The test requests none itself, because that frame would stand in for a missing one. Qt Quick
            // asks for a frame of its own for the changed Image: synchronised before the update, as in
            // pyramid-to-picture, it does not show the update's picture and is not counted; asked for
            // together with the update, it is the update's frame. The window's signals come from the render
            // thread through queued connections, so a synchronisation made before the update can be
            // delivered after it; the update therefore arms the count with a queued call, which is
            // delivered after every signal queued before it. The frame itself has no time to keep:
            // with another kind of map llvmpipe compiles the globe's shader again before the swap.
            let armed = false, early = 0, syncs = 0, swaps = 0, updateAt = 0, swapAt = 0;
            const arm = () => { armed = true; };
            const onUpdate = () => {
                if (image.status !== Image.Ready)
                    early += 1;
                updateAt = Date.now();
                Qt.callLater(arm);
            };
            const onSync = () => { if (armed) syncs += 1; };
            const onSwap = () => {
                if (syncs > swaps) {
                    swaps += 1;
                    swapAt = Date.now();
                }
            };
            r.scheduler.updateCountChanged.connect(onUpdate);
            window.afterSynchronizing.connect(onSync);
            window.frameSwapped.connect(onSwap);
            image.source = fixture(data.map);
            verify(image.status !== Image.Ready, "the swapped-in map loads asynchronously");
            compare(r.scheduler.updateCount, updatesBefore, "no scheduler update before the texture is ready");
            tryVerify(() => image.status === Image.Ready && r.view.ready, 10000, "the map did not load");
            tryVerify(() => swaps >= 1, 30000, "the frame of the map's update was not swapped");
            const servedMs = swapAt - updateAt;
            wait(1000);
            r.scheduler.updateCountChanged.disconnect(onUpdate);
            window.afterSynchronizing.disconnect(onSync);
            window.frameSwapped.disconnect(onSwap);
            console.log("pacing: texture load (" + data.tag + "): " + (r.scheduler.updateCount - updatesBefore) + " updates, "
                + swaps + " frames, the first " + servedMs + " ms after the update");
            compare(early, 0, "no scheduler update before the texture is ready");
            compare(r.scheduler.updateCount, updatesBefore + 1, "one scheduler update when the texture is ready");
            compare(syncs, 1, "one frame synchronised for the update");
            compare(swaps, 1, "one frame swapped for the update");
        }

        // A view paused while one of its maps loads for the first time: no update, and the globe does not
        // appear, whenever the map arrives; the resume makes one update, which shows it. Qt Quick itself asks
        // for a frame when an Image has finished loading, also a hidden one's, and that frame shows nothing new:
        // the frames are counted once everything requested up to the maps' arrival has been drained.
        function test_pausedDuringMapLoad_data() {
            return [
                { tag: "day", image: "dayMapImage", input: "dayMap", map: "day-pause.ktx" },
                { tag: "night", image: "nightMapImage", input: "nightMap", map: "night-pause.ktx" }
            ];
        }

        function test_pausedDuringMapLoad(data) {
            const props = { view: "wholeEarth", motion: "fixed" };
            props[data.input] = fixture(data.map);
            const r = create(props);
            const image = findChild(r.view, data.image), effect = findChild(r.view, "earthEffect");
            const window = r.view.Window.window;
            frameSpy.target = window;
            verify(r.scheduler.updateCount >= 1, "the view has made its first update");
            compare(image.status, Image.Loading, "paused while the map loads");
            r.view.pauseRequested = true;
            verify(r.view.paused);
            const updates = r.scheduler.updateCount;
            drainFrames(window);
            tryVerify(() => Object.values(mapImages).every(name => findChild(r.view, name).status === Image.Ready), 30000,
                "the maps did not load");
            compare(image.source.toString(), fixture(data.map));
            drainFrames(window);
            frameSpy.clear();
            wait(1000);
            compare(r.scheduler.updateCount, updates, "updates while paused");
            compare(frameSpy.count, 0, "frames while paused");
            verify(!effect.visible && !r.view.ready, "the globe is not shown while paused");

            r.view.pauseRequested = false;
            verify(!r.view.paused);
            compare(r.scheduler.updateCount, updates + 1, "one update on resume");
            verify(effect.visible && r.view.ready, "the update on resume shows the globe");
            drainFrames(window);
            verify(frameSpy.count >= 1, "a frame rendered on resume");
            wait(300);
            compare(r.scheduler.updateCount, updates + 1, "no further update");
        }

        // Two views with the same maps: the second finds the day and the night map in Qt's pixmap cache, loads its own
        // relief picture and shows its globe at once, not only with the next scheduled redraw.
        function test_secondViewShowsCachedMaps() {
            const first = create({ view: "wholeEarth", motion: "fixed" });
            waitShown(first);
            const second = create({ view: "wholeEarth", motion: "fixed" });
            verify(second.scheduler.intervalMs > 5000);
            tryVerify(() => second.view.ready, 2000, "the second view does not show the globe");
        }

        // --- Defaults and frame counter -------------------------------------------------

        function test_defaultMotion() {
            const r = create({});
            compare(r.view.motion, "fixed");
            compare(r.scheduler.effectiveMotion, "fixed");
            compare(r.view.maxFps, 30);
            compare(r.view.maxIntervalMs, 60000);
        }

        function test_frameCounter() {
            const r = runningOrbit({ debugLogPeriodMs: 1000 });
            waitShown(r);
            verify(!r.scheduler.counterRunning, "no log timer when the counter is off");
            wait(1200);
            compare(r.scheduler.framesPerMinute, 0);

            logWatch.target = r.scheduler;
            framesAtLog = -1;
            // Connected before the counter and reset with it in the same JS turn, so both count
            // the frames delivered from here to the log.
            frameWatch.target = r.view.Window.window;
            r.view.debugFrameCounter = true;
            framesSeen = 0;
            const startMs = Date.now();
            verify(r.scheduler.counterRunning);
            tryVerify(() => framesAtLog >= 0, 3000, "one log period");
            const fpm = r.scheduler.framesPerMinute;
            const periodMs = logAtMs - startMs;
            const expectedFpm = framesAtLog * 60000 / periodMs;
            console.log("pacing frame counter: " + fpm.toFixed(1) + " fpm (" + (fpm * periodMs / 60000).toFixed(2)
                + " frames), " + framesAtLog + " frames in the period of " + periodMs + " ms ("
                + expectedFpm.toFixed(1) + " fpm)");
            verify(Math.abs(fpm - expectedFpm) <= 60, fpm + " fpm vs " + framesAtLog + " frames in " + periodMs + " ms");
            frameWatch.target = null;
            logWatch.target = null;
            r.view.debugFrameCounter = false;
            verify(!r.scheduler.counterRunning);
        }
    }
}
