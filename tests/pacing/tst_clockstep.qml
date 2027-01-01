// SPDX-License-Identifier: MIT
// Headless tests of a system clock that is set while the assembled EarthView (build/package, see
// tools/build.sh) runs, under Mesa llvmpipe on Xvfb (tools/pacing-test.sh). Qt locks Date, so a test
// cannot step Date.now(), and clockStart and timeScale post an update, which a system clock that is set
// does not. The step is a change of the scheduler's systemClockOffsetMs instead: it is added to every
// reading of the system clock and nothing announces it.
// - the timer armed for a minute boundary: steps back and forwards, a step that is taken back, a firing
//   before the boundary, and the minute ticks switched off after a step;
// - a boost and a camera flight that run while the clock is set, and ones that start right after it;
// - the line of the debug frame counter for the period of a step.
// The clock runs at 10 simulated seconds per real second from 15 simulated seconds before a minute, so
// the regular interval is about 2054 ms and the wait for the minute about 1500 ms. Steps are given in
// real time. Real time only limits how long a case may hang.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/pacing.mjs" as Pacing
import "../../build/package/contents/ui/flight.mjs" as Flight
import "../../build/package/contents/ui/clouds.mjs" as Clouds

Item {
    id: root

    width: 192
    height: 108

    TestCase {
        id: testCase

        name: "ClockStep"
        when: windowShown

        readonly property int hangMs: 30000
        readonly property real warp: 10
        readonly property real boundary: Date.UTC(2024, 2, 20, 12, 1, 0)
        readonly property real minute: 60000
        readonly property real day: 86400000

        // Frames frameWatch received, and their number when the counter logged its period (-1 before).
        property int framesSeen: 0
        property int framesAtLog: -1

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
            }
        }

        // --- Helpers ------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/pacing/fixtures/" + name).toString();
        }

        // Creates an EarthView whose clock stands still, waits until it shows the globe and has swapped
        // every frame requested so far, and returns { view, scheduler }.
        function create(props) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const view = createTemporaryObject(component, root, Object.assign({
                width: root.width,
                height: root.height,
                cloudMode: "off",
                nightSky: false,
                solarEclipse: false,
                motion: "fixed",
                pixelWidth: 3840,
                pixelHeight: 2160,
                timeScale: 0,
                clockStart: boundary - 15000,
                dayMap: fixture("grey.png"),
                nightMap: fixture("night-black.png"),
                normalSpecularMap: fixture("flat.png")
            }, props));
            verify(view, "EarthView could not be instantiated");
            const scheduler = findChild(view, "redrawScheduler");
            verify(scheduler, "RedrawScheduler 'redrawScheduler' not found");
            tryVerify(() => view.ready, 30000, "the view did not become ready");
            drainFrames(view.Window.window);
            return { view: view, scheduler: scheduler };
        }

        // Waits until the scene graph has drawn everything requested so far: requests one more frame and
        // waits for a swap that follows a synchronisation made after the request.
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

        // Calls act() right after the count-th update from now on, in the next event-loop turn, when that
        // update has armed the timer: a busy machine cannot let the wait pass in between.
        function afterUpdates(r, count, act) {
            let left = count, done = false;
            const onUpdate = () => {
                left -= 1;
                if (left > 0)
                    return;
                r.scheduler.frameRequested.disconnect(onUpdate);
                Qt.callLater(() => { act(); done = true; });
            };
            r.scheduler.frameRequested.connect(onUpdate);
            return () => done;
        }

        // Records from now on every update (the instant shown, its minute and how far behind the clock it
        // was when the update began) and every wait the timer is armed with (with the number of updates
        // made before it).
        function record(r) {
            const log = { updates: [], waits: [], stop: null };
            let behind = NaN;
            const onBegin = t => { behind = r.scheduler.now() - t; };
            const onUpdate = () => {
                log.updates.push({ timeMs: r.scheduler.timeMs, minuteMs: r.scheduler.minuteMs, behindMs: behind });
            };
            const onWait = () => { log.waits.push({ ms: r.scheduler.timerIntervalMs, updates: log.updates.length }); };
            r.scheduler.aboutToUpdate.connect(onBegin);
            r.scheduler.frameRequested.connect(onUpdate);
            r.scheduler.timerIntervalMsChanged.connect(onWait);
            log.stop = () => {
                r.scheduler.aboutToUpdate.disconnect(onBegin);
                r.scheduler.frameRequested.disconnect(onUpdate);
                r.scheduler.timerIntervalMsChanged.disconnect(onWait);
            };
            return log;
        }

        // Sets the system clock by stepMs of real time and checks that the scheduler's clock follows.
        function setClock(r, stepMs) {
            const before = r.scheduler.now();
            r.scheduler.systemClockOffsetMs += stepMs;
            const moved = r.scheduler.now() - before - stepMs * r.view.timeScale;
            verify(moved >= 0 && moved <= 1000, "the clock moved by the step and " + moved + " ms");
        }

        // The regular interval, whole milliseconds, and 1 ms for a wait that ends after the boundary.
        function longestWait(r) {
            return Math.ceil(r.scheduler.intervalMs) + 1;
        }

        function checkWaits(r, log) {
            for (const wait of log.waits)
                verify(wait.ms <= longestWait(r), "after " + wait.updates + " updates the timer was armed with " + wait.ms
                    + " ms, longer than " + longestWait(r) + " ms");
        }

        function checkUpdates(log) {
            log.updates.forEach((u, i) => {
                verify(u.behindMs >= 0 && u.behindMs <= 1000, "update " + (i + 1) + " is " + u.behindMs + " ms behind the clock");
                compare(u.minuteMs, Pacing.minuteFloor(u.timeMs), "update " + (i + 1) + ": the minute shown");
            });
        }

        function text(log) {
            return log.updates.map(u => new Date(u.timeMs).toISOString()).join(" ") + "; waits "
                + log.waits.map(w => w.ms).join(" ") + " ms";
        }

        // A view with the minute ticks on whose timer is armed for the minute boundary; act(r) is called
        // in the event-loop turn after the update that armed it. Returns { view, scheduler, log }, the log
        // recording from before act.
        function atBoundaryWait(act) {
            const r = create({ minuteTicks: true });
            let wait = NaN, interval = NaN;
            const done = afterUpdates(r, 1, () => {
                wait = r.scheduler.timerIntervalMs;
                interval = r.scheduler.intervalMs;
                r.log = record(r);
                act(r);
            });
            r.view.timeScale = warp;
            tryVerify(done, hangMs, "the clock did not start");
            verify(interval > 2000 && interval < 2100, "regular interval " + interval);
            verify(wait < interval && wait > 1000, "armed for the minute boundary: " + wait + " ms");
            r.armedMs = wait;
            return r;
        }

        // No view of this test made a live-cloud request.
        function cleanupTestCase() {
            compare(JSON.stringify(Clouds.sharedHub.requestLog), "[]", "live-cloud requests were made");
        }

        // --- The wait for a minute boundary ---------------------------------------------

        function test_waitForMinute_data() {
            return [
                { tag: "back-1s", stepMs: -1000 },
                { tag: "back-5s", stepMs: -5000 },
                { tag: "back-1min", stepMs: -minute },
                { tag: "back-10min", stepMs: -10 * minute },
                { tag: "back-3days", stepMs: -3 * day },
                { tag: "forwards-5s", stepMs: 5000 },
                { tag: "forwards-10min", stepMs: 10 * minute },
                { tag: "forwards-3days", stepMs: 3 * day }
            ];
        }

        function test_waitForMinute(data) {
            const r = atBoundaryWait(r => setClock(r, data.stepMs));
            tryVerify(() => r.log.updates.length >= 4, hangMs, "no 4 updates after the step");
            r.log.stop();
            console.log("clock step " + data.tag + ": " + text(r.log));
            checkUpdates(r.log);
            checkWaits(r, r.log);
            // The wait under way ends with an update, unless what is left looks like an early firing.
            const early = Math.max(50, 0.05 * r.armedMs) + 2;
            for (const wait of r.log.waits.filter(w => w.updates === 0))
                verify(wait.ms <= early, "armed again with " + wait.ms + " ms instead of an update");
        }

        function test_backAndRightAgain() {
            const r = atBoundaryWait(r => setClock(r, -10 * minute));
            tryVerify(() => r.log.updates.length >= 1, hangMs, "no update after the step back");
            setClock(r, 10 * minute);
            const made = r.log.updates.length;
            tryVerify(() => r.log.updates.length >= made + 4, hangMs, "no 4 updates after the second step");
            r.log.stop();
            console.log("clock step back and right again: " + text(r.log));
            checkUpdates(r.log);
            checkWaits(r, r.log);
            verify(r.log.updates[made].timeMs >= boundary, "the clock is right again");
        }

        // A step back of 60 ms is what a timer that fires 60 ms early looks like.
        function test_earlyFiring() {
            const r = atBoundaryWait(r => setClock(r, -60));
            tryVerify(() => r.log.updates.length >= 2, hangMs, "no 2 updates");
            r.log.stop();
            console.log("clock step early firing: " + text(r.log));
            const first = r.log.updates[0], second = r.log.updates[1];
            verify(first.timeMs >= boundary, "an update " + (boundary - first.timeMs) + " ms before the minute");
            compare(first.minuteMs, Pacing.minuteFloor(first.timeMs));
            verify(second.timeMs - first.timeMs >= Math.floor(r.scheduler.intervalMs / 2) * warp,
                "a second update " + (second.timeMs - first.timeMs) + " ms after the first");
            checkWaits(r, r.log);
        }

        function test_minuteTicksOffAfterStep() {
            const r = atBoundaryWait(r => {
                setClock(r, -10 * minute);
                r.view.minuteTicks = false;
            });
            verify(r.scheduler.timerRunning);
            tryVerify(() => r.log.updates.length >= 2, hangMs, "no 2 updates");
            r.log.stop();
            checkWaits(r, r.log);
        }

        // --- Boost and flight -------------------------------------------------------------

        // Waits until the boost is over and the timer has made one more update. atMost: the updates
        // allowed from the step to the end of the boost (the end comes with the next animation tick).
        function checkBoostEnds(r, log, atMost) {
            tryVerify(() => !r.scheduler.boosting, hangMs, "the boost did not end");
            const made = log.updates.length;
            verify(made <= atMost, made + " updates until the boost ended");
            verify(!r.scheduler.flying, "no flight is left");
            verify(r.scheduler.timerRunning, "the single-shot timer takes over");
            tryVerify(() => log.updates.length > made, hangMs, "no update after the boost");
            log.stop();
            checkWaits(r, log);
        }

        function test_boost_data() {
            return [
                { tag: "back-10min", stepMs: -10 * minute, minuteTicks: false, again: 0, atMost: 1 },
                { tag: "back-10min-minuteTicks", stepMs: -10 * minute, minuteTicks: true, again: 0, atMost: 1 },
                { tag: "forwards-10min", stepMs: 10 * minute, minuteTicks: false, again: 0, atMost: 1 },
                // A new boost right after the step has its own end, not the one of the old clock.
                { tag: "back-10min-new-boost", stepMs: -10 * minute, minuteTicks: false, again: 500, atMost: Infinity }
            ];
        }

        function test_boost(data) {
            const r = create({ minuteTicks: data.minuteTicks });
            r.view.timeScale = warp;
            let log = null, boosting = false;
            const done = afterUpdates(r, 3, () => {
                boosting = r.scheduler.boosting;
                log = record(r);
                setClock(r, data.stepMs);
                if (data.again > 0)
                    r.scheduler.boost(data.again);
            });
            r.scheduler.boost(3000);
            tryVerify(done, hangMs, "the boost did not start");
            verify(boosting, "the boost runs when the clock is set");
            checkBoostEnds(r, log, data.atMost);
            console.log("clock step boost " + data.tag + ": " + text(log));
        }

        function test_flight_data() {
            return [
                { tag: "back-10min", stepMs: -10 * minute, posted: false },
                { tag: "back-10min-update-posted", stepMs: -10 * minute, posted: true },
                { tag: "forwards-10min", stepMs: 10 * minute, posted: false }
            ];
        }

        function test_flight(data) {
            const r = create({});
            r.view.timeScale = warp;
            let log = null, flying = false;
            const done = afterUpdates(r, 3, () => {
                flying = r.scheduler.flying;
                log = record(r);
                setClock(r, data.stepMs);
                if (data.posted)
                    r.scheduler.boost(0);
            });
            r.view.lon += 90;
            tryVerify(done, hangMs, "the flight did not start");
            verify(flying, "the flight is under way when the clock is set");
            checkBoostEnds(r, log, 1);
            for (const key of Flight.KEYS)
                compare(r.view.cameraParams[key], r.scheduler.targetCamera[key], "the camera is the target: " + key);
            console.log("clock step flight " + data.tag + ": " + text(log));
        }

        // A flight that starts with the first update after the step runs on the new clock to its end.
        function test_flightAfterStep() {
            const r = create({});
            r.view.timeScale = warp;
            let log = null;
            const done = afterUpdates(r, 3, () => {
                log = record(r);
                setClock(r, -10 * minute);
                r.view.lon += 90;
            });
            r.view.lon += 90;
            tryVerify(done, hangMs, "the first flight did not start");
            checkBoostEnds(r, log, Infinity);
            verify(log.updates.length > 3, log.updates.length + " updates: the second flight did not fly");
            for (const key of Flight.KEYS)
                compare(r.view.cameraParams[key], r.scheduler.targetCamera[key], "the camera is the target: " + key);
        }

        // --- Frame counter ----------------------------------------------------------------

        function test_frameCounter() {
            const r = create({ motion: "orbit", debugLogPeriodMs: 1000 });
            r.view.timeScale = warp;
            logWatch.target = r.scheduler;
            framesAtLog = -1;
            // Connected before the counter and reset with it in the same turn, so both count the frames
            // delivered from here to the log.
            frameWatch.target = r.view.Window.window;
            r.view.debugFrameCounter = true;
            framesSeen = 0;
            setClock(r, -10 * minute);
            tryVerify(() => framesAtLog >= 0, hangMs, "one log period");
            const fpm = r.scheduler.framesPerMinute;
            console.log("clock step frame counter: " + fpm.toFixed(1) + " fpm, " + framesAtLog + " frames in the period");
            verify(fpm > 0, fpm + " fpm");
            verify(fpm <= framesAtLog * 60 + 60, fpm + " fpm for " + framesAtLog + " frames in a period of at least 1000 ms");
            frameWatch.target = null;
            logWatch.target = null;
            r.view.debugFrameCounter = false;
        }
    }
}
