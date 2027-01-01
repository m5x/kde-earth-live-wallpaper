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
//   size changes;
// - the debug frame counter: a flight, a cut, a target too near for a flight and a resume after a change or a
//   cancelled flight start its period again, so no line holds a flight or two views; another setting does not.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/camera.mjs" as Camera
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

        // --- Frame counter helpers ------------------------------------------------------

        // A period shorter than the flights here. Qt times a timer below 2 s precisely.
        readonly property int counterPeriodMs: 1900

        // A settled view whose counter has just been switched on, and what it did: one entry of updates per
        // scheduler update and one of lines per line written, each with the real time and the frames swapped
        // so far; a line also with its rate and the number of updates so far.
        function createCounting(props, on) {
            const r = create(Object.assign({ debugLogPeriodMs: counterPeriodMs, sunLiveImage: false }, props));
            waitShown(r);
            settle(200);
            r.logTimer = Array.from(r.scheduler.resources).find(o => o.repeat === true && o.interval === counterPeriodMs);
            verify(r.logTimer, "the counter's timer");
            r.updates = [];
            r.lines = [];
            r.scheduler.frameRequested.connect(() => r.updates.push({ at: Date.now(), frames: frameSpy.count, flying: r.scheduler.flying }));
            // Runs after the scheduler's own handler, which has written the line.
            r.logTimer.triggered.connect(() => r.lines.push({ at: Date.now(), frames: frameSpy.count, updates: r.updates.length,
                fpm: r.scheduler.framesPerMinute, flying: r.scheduler.flying }));
            frameSpy.clear();
            r.view.debugFrameCounter = on;
            r.onAt = Date.now();
            return r;
        }

        // Has the view drawn at least five frames within the period in progress, and nothing left to draw.
        function drawFive(r) {
            const frames = () => frameSpy.count - (r.lines.length > 0 ? r.lines[r.lines.length - 1].frames : 0);
            for (let i = 0; i < 1000 && frames() < 5; ++i) {
                r.view.boost(0);
                drainFrames(r.view.Window.window);
            }
            verify(frames() >= 5, "the old view draws");
        }

        // The frames a line counted, when its period began at the real time from.
        function counted(line, from) {
            return line.fpm * Math.max(counterPeriodMs, line.at - from) / 60000;
        }

        // Checks the first line after the update with the index at, which started the period again: it comes a full
        // period after that update and counts the frames swapped since then and no others.
        function checkRestartedAt(r, at, label) {
            tryVerify(() => r.lines.some(l => l.updates > at), counterPeriodMs + 30000, label + ": a line");
            const start = r.updates[at], line = r.lines.find(l => l.updates > at);
            const frames = line.frames - start.frames, seen = counted(line, start.at);
            console.log("flight counter " + label + ": the line " + (line.at - start.at) + " ms after the restart counts " + seen.toFixed(1)
                + " frames, " + frames + " swapped since and " + start.frames + " before, " + (line.updates - at) + " updates");
            verify(line.at - start.at >= 0.95 * counterPeriodMs, label + ": a full period, not " + (line.at - start.at) + " ms");
            // A swap reaches the counter and the spy one after the other, so a line can come between.
            verify(Math.abs(seen - frames) <= 1.1, label + ": " + seen + " frames counted, " + frames + " since the restart");
            return { line: line, frames: frames, updates: line.updates - at };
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

        // --- The debug frame counter ------------------------------------------------------

        function test_counterOverFlight_data() {
            return [
                { tag: "one flight", on: true },
                { tag: "a second change during the flight", on: true, second: true },
                { tag: "switched on during the flight", on: false }
            ];
        }

        // Every update of a flight starts the counter's period again: no line is written before the landing, and the
        // first one comes a full period after it, with the landing update alone. The frame of the last animation tick
        // may swap after the landing too. Xvfb draws the flight's frames faster than the refresh rate it reports, by
        // which Qt Quick advances its timers during an animation; they are ahead of the clock at the landing, and the
        // line then comes up to a period later still.
        function test_counterOverFlight(data) {
            const r = createCounting({ lat: 50, lon: 14 }, data.on);
            if (data.on)
                drawFive(r);
            const from = r.updates.length;
            const preset = Camera.viewPreset("closeUp");
            for (const key of Object.keys(preset))
                r.view[key] = preset[key];
            tryVerify(() => r.view.flying, 30000, "the change of view flies");
            verify(r.view.flightDurationMs > 1.5 * counterPeriodMs, "longer than the period: " + r.view.flightDurationMs);
            if (data.second || !data.on) {
                tryVerify(() => r.updates.length > from + 5, 30000, "the flight is under way");
                verify(r.view.flying);
                if (data.second)
                    r.view.lon = -100;
                else
                    r.view.debugFrameCounter = true;
            }
            tryVerify(() => !r.view.flying, 60000, "the flight lands");
            const landing = r.updates.length - 1;
            verify(r.updates[landing - 1].flying && !r.updates[landing].flying, "the landing update");
            compare(r.lines.filter(l => l.updates > from && l.updates <= landing).length, 0, "lines during the flight");
            const first = checkRestartedAt(r, landing, data.tag);
            compare(first.updates, 1, "the landing update alone");
            verify(first.frames <= 2, first.frames + " frames");
            r.view.debugFrameCounter = false;
        }

        function test_counterRestarts_data() {
            return [
                { tag: "a cut to another body", change: r => { r.view.body = "sun"; } },
                { tag: "a cut with other entries in the same turn", change: r => { r.view.lon = -100; r.view.body = "sun"; r.view.zoom = 1.5; } },
                { tag: "a cut during a flight", fly: true, change: r => { r.view.body = "sun"; } },
                { tag: "a target too near for a flight", change: r => { r.view.lon = 14.01; } },
                { tag: "a change while paused", change: r => {
                    r.view.pauseRequested = true;
                    r.view.lon = -100;
                    wait(50); // the posted update does nothing while paused
                    r.view.pauseRequested = false;
                } },
                { tag: "a pause during a flight", fly: true, change: r => {
                    r.view.pauseRequested = true;
                    wait(50);
                    r.view.pauseRequested = false;
                } }
            ];
        }

        // The other changes of what is on the screen: the update that shows the change starts the period again, and
        // no frame from before it is in a line.
        function test_counterRestarts(data) {
            const r = createCounting({ lat: 50, lon: 14 }, true);
            drawFive(r);
            if (data.fly) {
                r.view.lon = 100;
                tryVerify(() => r.view.flying, 30000, "the place change flies");
                wait(300);
                verify(r.view.flying);
            }
            const from = r.updates.length;
            data.change(r);
            tryVerify(() => r.updates.length > from, 30000, "the update that shows the change");
            verify(!r.updates[from].flying && !r.view.flying, "no flight after the change");
            verify(r.updates[from].frames >= 5, "frames before the change");
            checkRestartedAt(r, from, data.tag);
            r.view.debugFrameCounter = false;
        }

        // A setting that moves no camera leaves the period alone: its line holds the frames from before the change too.
        function test_counterKeptOverOtherSetting() {
            const r = createCounting({ lat: 50, lon: 14 }, true);
            drawFive(r);
            const from = r.updates.length, lines = r.lines.length, start = lines > 0 ? r.lines[lines - 1] : { at: r.onAt, frames: 0 };
            r.view.maxFps = 20;
            tryVerify(() => r.updates.length > from, 30000, "the update of the setting");
            tryVerify(() => r.lines.length > lines, counterPeriodMs + 30000, "the period's line");
            const line = r.lines[lines], frames = line.frames - start.frames, seen = counted(line, start.at);
            console.log("flight counter another setting: the line " + (line.at - start.at) + " ms after the period's start counts " + seen.toFixed(1)
                + " frames of " + frames);
            verify(frames >= 5 && Math.abs(seen - frames) <= 1.1, seen + " frames counted, " + frames + " since the period's start");
            r.view.debugFrameCounter = false;
        }

        // Starting the log timer again keeps its binding to the switch.
        function test_counterOffAfterRestart() {
            const r = createCounting({ lat: 50, lon: 14 }, true);
            drawFive(r);
            const from = r.updates.length;
            r.view.lon = 14.01;
            tryVerify(() => r.updates.length > from, 30000, "the update that shows the change");
            verify(r.scheduler.counterRunning, "the counter goes on");
            r.view.debugFrameCounter = false;
            verify(!r.scheduler.counterRunning, "switched off");
            const lines = r.lines.length;
            // A change without the counter does not start it.
            r.view.lon = 14;
            wait(counterPeriodMs + 500);
            verify(!r.scheduler.counterRunning, "still off");
            compare(r.lines.length, lines, "a line while off");
            drainFrames(r.view.Window.window);
            const on = { at: Date.now(), frames: frameSpy.count };
            r.view.debugFrameCounter = true;
            verify(r.scheduler.counterRunning, "on again");
            tryVerify(() => r.lines.length > lines, counterPeriodMs + 30000, "a line");
            const line = r.lines[lines], frames = line.frames - on.frames;
            verify(line.at - on.at >= 0.95 * counterPeriodMs, "a full period");
            verify(Math.abs(counted(line, on.at) - frames) <= 1.1, "counts anew");
            r.view.debugFrameCounter = false;
        }
    }
}
