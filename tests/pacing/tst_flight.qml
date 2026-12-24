// SPDX-License-Identifier: MIT
// Headless camera-flight tests of the assembled EarthView (build/package, see tools/build.sh)
// under Mesa llvmpipe on Xvfb (tools/pacing-test.sh). The clock is frozen (timeScale 0) and the
// motion fixed, so normal pacing waits maxIntervalMs and every update or frame in the
// observation windows comes from the flight. Scheduler updates are counted with updateCount;
// frames with a SignalSpy on the window's frameSwapped.
// - an antipodal place change: duration, updates within the band, the exact target at the
//   end, then normal pacing and zero frames;
// - the longest flight over the validated ranges (heading −180° → 180°);
// - the shortest way across the antimeridian; retargeting mid-flight without a jump;
// - no flight at start-up and none on resume (the zero-frame window after the resume starts
//   once drainFrames has seen every frame requested so far swapped); motion, orbit speed and
//   size changes.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/pacing.mjs" as Pacing
import "../../build/package/contents/ui/flight.mjs" as Flight

Item {
    id: root

    width: 192
    height: 108

    TestCase {
        id: testCase

        name: "Flight"
        when: windowShown

        // Band of the scheduler updates during a flight of d ms at maxFps:
        // [expected · bandLow − 1, expected · bandHigh + 2] with expected = d · maxFps / 1000.
        readonly property real bandLow: 0.8
        readonly property real bandHigh: 1.15

        // Cameras written by the scheduler, one per update (while sampling), and for each the real time of
        // the sample and the start of the flight in progress (real ms).
        property var samples: []
        property var sampleTimes: []

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        Connections {
            id: sampler
            target: null
            function onFrameRequested() {
                testCase.samples.push(sampler.target.camera);
                testCase.sampleTimes.push({ at: Date.now(), flightStart: sampler.target.flightStartReal });
            }
        }

        // --- Helpers ------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/pacing/fixtures/" + name).toString();
        }

        function create(props) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const view = createTemporaryObject(component, root, Object.assign({
                width: root.width,
                height: root.height,
                cloudMode: "off",
                nightSky: false,
                motion: "fixed",
                timeScale: 0,
                clockStart: Date.UTC(2024, 2, 20, 12, 0, 0),
                dayMap: fixture("grey.png"),
                nightMap: fixture("night-black.png"),
                normalSpecularMap: fixture("flat.png")
            }, props));
            verify(view, "EarthView could not be instantiated");
            const scheduler = findChild(view, "redrawScheduler");
            verify(scheduler, "RedrawScheduler 'redrawScheduler' not found");
            return { view: view, scheduler: scheduler };
        }

        // Waits until the view shows the globe and has swapped every frame requested so far
        // (drainFrames): the first one compiles the globe's shader, which can take many seconds on a
        // loaded host.
        function waitShown(r) {
            frameSpy.target = r.view.Window.window;
            verify(frameSpy.valid, "the window does not expose frameSwapped");
            tryVerify(() => r.view.ready, 30000, "the view did not become ready");
            drainFrames(r.view.Window.window);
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
        // fixed wait alone does not show that, because the frame of the resume's update, or of the
        // flight cancelled by the pause, can keep the GUI thread busy in its polish and
        // synchronisation longer than any fixed wait on a loaded host, and that frame's swap then
        // arrives after the wait.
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

        function wrap180(a) {
            return Pacing.wrap180(a);
        }

        function sameCamera(a, b) {
            for (const key of Flight.KEYS) {
                if (a[key] !== b[key])
                    return false;
            }
            return true;
        }

        function cameraText(c) {
            return Flight.KEYS.map(k => k + "=" + c[k]).join(" ");
        }

        // Runs one flight started by change(r) on a settled view and checks it: duration,
        // updates within the band, the exact target at the end, normal pacing afterwards and
        // zero frames after it. Returns { updates, frames, durationMs }.
        function fly(r, change, expectedMs, label) {
            settle(200);
            const updates0 = r.scheduler.updateCount;
            samples = [];
            sampler.target = r.scheduler;
            frameSpy.clear();
            const start = Date.now();
            change(r);
            tryVerify(() => r.view.flying, 1000, label + ": the camera flies");
            verify(r.scheduler.boosting, label + ": the flight drives the boost");
            verify(!r.scheduler.timerRunning, label + ": the timer waits during the flight");
            verify(Math.abs(r.view.flightDurationMs - expectedMs) <= 1,
                label + ": duration " + r.view.flightDurationMs + " ms, expected " + expectedMs + " ms");
            tryVerify(() => !r.view.flying, expectedMs + 3000, label + ": the flight settles");
            const elapsed = Date.now() - start;
            const updates = r.scheduler.updateCount - updates0;
            const frames = frameSpy.count;
            sampler.target = null;
            verify(!r.scheduler.boosting, label + ": the boost ends with the flight");
            verify(r.scheduler.timerRunning, label + ": the single-shot timer takes over");
            compare(r.scheduler.timerIntervalMs, Math.ceil(r.view.maxIntervalMs), label + ": normal pacing (frozen clock)");
            verify(sameCamera(r.view.cameraParams, r.scheduler.targetCamera),
                label + ": the last camera is the target: " + cameraText(r.view.cameraParams));
            const expected = expectedMs * r.view.maxFps / 1000;
            console.log("flight " + label + ": " + expectedMs.toFixed(1) + " ms computed, settled after " + elapsed
                + " ms real; " + updates + " scheduler updates (" + expected.toFixed(1) + " at " + r.view.maxFps
                + " fps), " + frames + " frames swapped");
            verify(updates >= expected * bandLow - 1 && updates <= expected * bandHigh + 2,
                label + ": " + updates + " updates outside [" + (expected * bandLow - 1).toFixed(1) + ", "
                + (expected * bandHigh + 2).toFixed(1) + "]");
            wait(100); // the frame of the last animation tick may still swap
            compare(countFrames(2000), 0, label + ": frames after the flight settled");
            return { updates: updates, frames: frames, durationMs: expectedMs };
        }

        // --- Flights --------------------------------------------------------------------

        function test_antipodalPlaceChange() {
            const r = create({ lat: 0, lon: 0 });
            waitShown(r);
            const expectedMs = 1000 * Math.log(180 / 0.02) / 1.6;
            fly(r, r => { r.view.lon = 180; }, expectedMs, "antipodal place change (0, 0) → (0, 180)");
            compare(r.view.cameraParams.lon, -180);
            compare(r.view.cameraParams.lat, 0);
        }

        function test_longestFlight() {
            const r = create({ heading: -180 });
            waitShown(r);
            const expectedMs = 1000 * Math.log(360 / 0.02) / 1.6;
            fly(r, r => { r.view.heading = 180; }, expectedMs, "longest flight (heading −180° → 180°)");
            compare(r.view.cameraParams.heading, 180);
        }

        function test_shortestWay() {
            const r = create({ lat: 10, lon: 170 });
            waitShown(r);
            const expectedMs = 1000 * Math.log(20 / 0.02) / 1.6;
            fly(r, r => { r.view.lon = -170; }, expectedMs, "lon 170 → −170");
            verify(samples.length > 10, samples.length + " samples");
            for (const camera of samples) {
                const lon = camera.lon;
                verify((lon >= 170 && lon < 180) || (lon >= -180 && lon <= -170), "camera longitude off the 20° arc: " + lon);
            }
            compare(samples[samples.length - 1].lon, -170);
        }

        // The second flight starts from the camera the last update of the first one showed, and every later
        // update shows a camera of that flight's path (flight.mjs), for an instant between the sample before it
        // and its own: the update reads the clock between the two. A late update makes a longer step, as far
        // as the flight goes in that time and no further.
        function test_retargetMidFlight() {
            const r = create({ lat: 0, lon: 0 });
            waitShown(r);
            settle(200);
            samples = [];
            sampleTimes = [];
            sampler.target = r.scheduler;
            r.view.lon = 180;
            tryVerify(() => r.view.flying, 1000);
            wait(1000);
            const first = r.scheduler.flightStartReal;
            r.view.lat = 30;
            r.view.lon = -90;
            tryVerify(() => r.scheduler.flightStartReal !== first, 30000, "the second flight starts");
            tryVerify(() => !r.view.flying, 10000, "the second flight settles");
            sampler.target = null;

            const from = sampleTimes.findIndex(t => t.flightStart !== first), start = sampleTimes[from].flightStart;
            verify(from > 1, "the first flight moved the camera");
            verify(Math.abs(wrap180(samples[from - 1].lon - 180)) > 1, "retargeted before its end");
            const target = r.scheduler.targetCamera, offsets = Flight.flightOffsets(samples[from - 1], target);
            const settleSec = Flight.settleSeconds(offsets);
            // How far the camera is from the target: latitude and longitude, degrees.
            const left = camera => [Math.abs(camera.lat - target.lat), Math.abs(wrap180(camera.lon - target.lon))];
            const leftAt = real => left(Flight.flightCamera(target, offsets, (real - start) / 1000, settleSec));
            let longest = 0;
            for (let i = from; i < samples.length; ++i) {
                const now = left(samples[i]), most = leftAt(i === from ? start : sampleTimes[i - 1].at), least = leftAt(sampleTimes[i].at);
                longest = Math.max(longest, Math.abs(wrap180(samples[i].lon - samples[i - 1].lon)));
                for (const k of [0, 1])
                    verify(now[k] <= most[k] + 1e-9 && now[k] >= least[k] - 1e-9, "update " + (i - from + 1) + " after the retarget: "
                        + now[k] + "° of " + (k === 0 ? "latitude" : "longitude") + " to the target, not within " + least[k] + "° to " + most[k] + "°");
            }
            const jump = Math.abs(wrap180(samples[from].lon - samples[from - 1].lon));
            console.log("flight retarget: " + (samples.length - from) + " updates after the retarget, longitude step " + jump.toFixed(6)
                + "° at it and at most " + longest.toFixed(2) + "° after it");
            verify(jump < 1e-9, "the retarget jumped by " + jump + "°");
            const last = samples[samples.length - 1];
            compare(last.lat, 30);
            compare(last.lon, -90);
        }

        // --- No flight ------------------------------------------------------------------

        function test_noFlightAtStartUp() {
            const r = create({ lat: 40, lon: -98, view: "closeUp", zoom: 3, heading: 30 });
            verify(!r.view.flying, "no flight while starting");
            verify(!r.scheduler.boosting);
            compare(r.view.cameraParams.lat, 40);
            compare(r.view.cameraParams.lon, -98);
            compare(r.view.cameraParams.zoom, 3);
            compare(r.view.cameraParams.heading, 30);
            verify(sameCamera(r.view.cameraParams, r.scheduler.targetCamera), "the first update shows the target");
            waitShown(r);
            settle(200);
            compare(countFrames(1000), 0, "frames after start-up");
            verify(!r.view.flying);
            compare(r.view.flightDurationMs, 0, "no flight happened");
        }

        function test_noFlightOnResume() {
            const r = create({ lat: 0, lon: 0 });
            waitShown(r);
            settle(200);
            r.view.lon = 120;
            tryVerify(() => r.view.flying, 1000);
            wait(500);
            r.view.pauseRequested = true;
            verify(r.view.paused);
            verify(!r.view.flying, "pausing cancels the flight");
            verify(!r.scheduler.boosting);
            r.view.lat = -20;
            r.view.lon = -60;
            wait(300); // the posted update of the changes does nothing while paused
            const updates0 = r.scheduler.updateCount;
            r.view.pauseRequested = false;
            compare(r.scheduler.updateCount, updates0 + 1, "one synchronous update on resume");
            verify(!r.view.flying, "no flight on resume");
            verify(!r.scheduler.boosting, "no boost on resume");
            compare(r.view.cameraParams.lat, -20);
            compare(r.view.cameraParams.lon, -60);
            // The resume's frame can take longer than any fixed wait on a loaded host; the
            // zero-frame window starts once every frame requested so far has been swapped.
            frameSpy.clear();
            const drainStart = Date.now();
            drainFrames(r.view.Window.window);
            console.log("flight: resume drained " + frameSpy.count + " frames in " + (Date.now() - drainStart) + " ms");
            compare(countFrames(1000), 0, "frames after resume");
            compare(r.scheduler.updateCount, updates0 + 1);
        }

        function test_motionAndOtherChanges() {
            const r = create({ lat: 0, lon: 100 });
            waitShown(r);
            settle(200);
            // fixed → sun: the camera flies to the sun-relative longitude.
            r.view.motion = "sun";
            tryVerify(() => r.view.flying, 1000, "a motion change flies");
            tryVerify(() => !r.view.flying, 10000);
            verify(sameCamera(r.view.cameraParams, r.scheduler.targetCamera));
            wait(100);
            compare(countFrames(500), 0);
            // An orbit speed change re-bases the orbit and starts no flight.
            const updates0 = r.scheduler.updateCount;
            r.view.orbitSpeed = 2;
            wait(300);
            verify(!r.view.flying, "an orbit speed change starts no flight");
            compare(r.scheduler.updateCount, updates0 + 1);
            // A size change renders exactly one frame.
            r.view.pixelHeight = 2000;
            compare(countFrames(300), 1, "a size change renders one frame");
            verify(!r.view.flying);
        }
    }
}
