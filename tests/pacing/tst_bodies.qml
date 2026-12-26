// SPDX-License-Identifier: MIT
// Headless pacing tests of the bodies shown instead of the Earth (EarthView.body) under Mesa
// llvmpipe on Xvfb (tools/pacing-test.sh, which writes the map sets build/pacing/fixtures/set-<n>/,
// each loaded by one case only, so its maps are not in Qt's pixmap cache when the case loads them):
// - a switch sequence earth → moon → saturn → mars → earth: a cut (no flight), one update for the
//   switch plus at most one per map that reached Image.Ready, a frame per update (and the one more
//   frame Qt Quick requests once a new map has been uploaded), nothing afterwards, and only the
//   shown body's maps holding a source;
// - the release order in both directions, with the Earth's maps cold and warm in the pixmap cache:
//   every old map source cleared, then a synchronised and swapped frame, then the first new map
//   source; never an old and a new map source at once;
// - nothing while paused: a body change draws and loads nothing until the resume;
// - the rate of a rotating body in "sun" (Jupiter, in both 4K orientations) and of Mars in "fixed"
//   follows the one-pixel rule with the body's rotation and sub-solar rate; the Earth's is as before.
//   The rates here and below are checked on the updates the rule makes in 2 s (20 at 100 ms), however
//   long they take (followUpdates, checkRate);
// - the Earth-only parts off: no night-sky Moon and planets, no eclipse term;
// - the band term (bandAnimation): for Jupiter and Saturn in Whole Earth and Close-up, both 4K
//   orientations, the interval is the shorter of the band term and the body rule (pacing.mjs
//   bandIntervalMs, no floor); off for Jupiter without the switch and for Mars, the Moon and Uranus
//   with it; nothing while paused; a toggle while running changes the interval at the next update
//   and off leaves every flow uniform at rest;
// - the rate of "As seen from the Earth" (fromEarth) for Jupiter and the Moon follows its rule.
// The clock stands still unless a case runs it; the night sky, the clouds and the eclipse are off
// unless a case turns them on.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/pacing.mjs" as Pacing
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/bodylook.mjs" as BodyLook

Item {
    id: root

    width: 192
    height: 108

    TestCase {
        id: testCase

        name: "BodyPacing"
        when: windowShown

        readonly property real t0: Date.UTC(2026, 0, 15, 12, 0, 0)
        // The rate cases: the time warp makes the interval targetInterval real ms, and they follow the
        // updates the rule makes in period real ms. bandHigh: how far the updates may exceed the rule's
        // rate over the time that passed (checkRate).
        readonly property int period: 2000
        readonly property real targetInterval: 100
        readonly property real bandHigh: 0.1

        // Frames swapped, counted by a Connections connected before any view's.
        property int framesSeen: 0
        // The release-order timeline (test_releaseOrder): the window's synchronised and swapped frames
        // through Connections connected before the view's own, so they are delivered in the same order.
        property var timeline: null

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        SignalSpy {
            id: flyingSpy
            signalName: "flyingChanged"
        }

        Connections {
            id: frameWatch
            target: null
            function onFrameSwapped() {
                testCase.framesSeen += 1;
                testCase.diag += "F";
            }
        }

        // The order of the scheduler's updates (U) and the swapped frames (F) of a switch, for the log.
        property string diag: ""
        Connections {
            id: updateWatch
            target: null
            function onFrameRequested() {
                testCase.diag += "U";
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

        // An EarthView with the clock standing still at t0, the clouds, the night sky and the eclipse
        // off: { view, scheduler, window }.
        function create(props, parentItem) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const parent = parentItem ? parentItem : root;
            const view = createTemporaryObject(component, parent, Object.assign({
                width: parent.width, height: parent.height, motion: "fixed", timeScale: 0, clockStart: testCase.t0,
                cloudMode: "off", nightSky: false, solarEclipse: false
            }, props));
            verify(view, "EarthView could not be instantiated");
            const scheduler = findChild(view, "redrawScheduler");
            verify(scheduler);
            return { view: view, scheduler: scheduler, window: view.Window.window };
        }

        // Waits until the view shows its body and the switch is over.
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
            frameSpy.target = r.window;
            r.scheduler.frameRequested.connect(onUpdate);
            frameSpy.clear();
            const start = Date.now();
            tryVerify(() => records.length >= count, 30000, "the view did not make " + count + " updates");
            r.scheduler.frameRequested.disconnect(onUpdate);
            return { records: records, updates: r.scheduler.updateCount - updates, frames: frameSpy.count,
                elapsedMs: Date.now() - start };
        }

        // Checks a run of followUpdates against the rule: ruleAt(t) is the interval, real ms, of an update
        // that shows the instant t. Every update armed the timer with the rule's interval at its own
        // instant, whole ms rounded up and shortened by its lateness (by at most half), requested one
        // frame and has it, within 2: one may be in flight at each end of the run. No more updates came
        // than the rule allows in the time that passed. A late machine makes them fewer, never more.
        function checkRate(run, label, ruleAt) {
            run.records.forEach((u, i) => {
                const at = label + ": update " + (i + 1) + ": ", rule = ruleAt(u.armedAt);
                verify(Math.abs(u.intervalMs - rule) < 1e-6 * rule, at + "interval " + u.intervalMs + ", rule " + rule);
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

        readonly property var earthImages: ["dayMapImage", "nightMapImage", "normalSpecularImage", "coarseReliefImage", "cloudMapImageA", "cloudMapImageB"]
        readonly property var bodyImages: ["bodyMapImage", "ringMapImage"]

        function held(r, names) {
            return names.filter(name => findChild(r.view, name).source.toString() !== "");
        }

        // --- The switch -------------------------------------------------------------------

        // earth → moon → saturn → mars → earth: each a cut with one update for the switch and at most
        // one per loaded map, the frames of those updates, nothing afterwards.
        function test_switchSequence() {
            const r = create(mapSet(0));
            frameWatch.target = r.window;
            waitReady(r, "earth");
            drainFrames(r.window);
            flyingSpy.target = r.scheduler;
            const maps = { moon: 1, saturn: 2, mars: 1, earth: 3 };
            for (const body of ["moon", "saturn", "mars", "earth"]) {
                flyingSpy.clear();
                const flightMs = r.view.flightDurationMs;
                const updates = r.scheduler.updateCount;
                framesSeen = 0;
                diag = "";
                updateWatch.target = r.scheduler;
                r.view.body = body;
                waitReady(r, body);
                // The frames of the updates made so far are delivered once a requested frame is.
                const delta = r.scheduler.updateCount - updates;
                wait(200);
                const framesBeforeDrain = framesSeen;
                drainFrames(r.window);
                console.log("bodies: switch to " + body + ": " + delta + " updates, " + framesBeforeDrain + " frames " + diag);
                verify(delta >= 1 && delta <= 1 + maps[body], body + ": " + delta + " updates for " + maps[body] + " maps");
                // One frame per update, and at most one more: the frame Qt Quick's texture provider
                // requests once a newly loaded map has been uploaded for the item that samples it.
                verify(framesBeforeDrain >= 1 && framesBeforeDrain <= delta + 1, body + ": " + framesBeforeDrain + " frames for " + delta
                    + " updates");
                compare(flyingSpy.count, 0, body + ": no flight");
                verify(!r.view.flying);
                compare(r.view.flightDurationMs, flightMs, body + ": no new flight");
                // Nothing afterwards.
                const after = r.scheduler.updateCount;
                framesSeen = 0;
                wait(1000);
                compare(r.scheduler.updateCount, after, body + ": no update afterwards");
                compare(framesSeen, 0, body + ": no frame afterwards");
                // Only the shown body's maps hold a source.
                if (body === "earth") {
                    compare(held(r, bodyImages).length, 0, "no body map with the Earth");
                    compare(held(r, ["dayMapImage", "nightMapImage", "normalSpecularImage"]).length, 3);
                } else {
                    compare(held(r, earthImages).length, 0, body + ": no Earth map");
                    compare(held(r, bodyImages).join(","), body === "saturn" ? "bodyMapImage,ringMapImage" : "bodyMapImage");
                    compare(findChild(r.view, "bodyMapImage").source.toString(), mapSet(0).bodyMapBase + BodyLook.bodyLook(body).map);
                }
            }
            frameWatch.target = null;
        }

        // --- Release order ----------------------------------------------------------------

        function test_releaseOrder_data() {
            return [
                { tag: "earth-to-mars", from: "earth", to: "mars", set: 1, warm: false },
                { tag: "mars-to-earth", from: "mars", to: "earth", set: 2, warm: false },
                { tag: "earth-to-mars-warm", from: "earth", to: "mars", set: 3, warm: true },
                { tag: "mars-to-earth-warm", from: "mars", to: "earth", set: 4, warm: true }
            ];
        }

        // One timeline of every map image's source and status changes and the window's synchronised
        // and swapped frames (connected before the view's own connection): every old map source is
        // cleared, then a frame is synchronised and swapped, then the first new map source is set,
        // and at no event an old and a new map hold a source at once. Warm: a second view in the same
        // window still shows the Earth with the same maps, so they stay in the pixmap cache.
        function test_releaseOrder(data) {
            const maps = mapSet(data.set);
            let other = null;
            if (data.warm) {
                other = create(Object.assign({ cloudMode: "bundled" }, maps));
                waitReady(other, "earth");
            }
            const r = create(Object.assign({ body: data.from, cloudMode: "bundled" }, maps));
            waitReady(r, data.from);
            drainFrames(r.window);
            const names = earthImages.concat(bodyImages);
            const oldNames = data.from === "earth" ? earthImages : bodyImages;
            const newNames = data.from === "earth" ? bodyImages : earthImages;
            const state = {};
            const log = [];
            const handlers = [];
            timeline = log;
            timelineWatch.target = r.window;
            for (const name of names) {
                const image = findChild(r.view, name);
                state[name] = image.source.toString() !== "";
                const onSource = () => log.push({ kind: "source", name: name, has: image.source.toString() !== "" });
                const onStatus = () => log.push({ kind: "status", name: name, status: image.status });
                image.sourceChanged.connect(onSource);
                image.statusChanged.connect(onStatus);
                handlers.push({ image: image, onSource: onSource, onStatus: onStatus });
            }
            verify(oldNames.some(name => state[name]), "an old map holds a source before the switch");
            if (data.from === "earth")
                verify(state.cloudMapImageA || state.cloudMapImageB, "a cloud map is held before the switch");

            r.view.body = data.to;
            waitReady(r, data.to);
            if (data.to === "earth")
                tryVerify(() => findChild(r.view, "cloudLayer").cloudsOn, 10000, "the cloud map is shown again");
            timelineWatch.target = null;
            timeline = null;
            for (const h of handlers) {
                h.image.sourceChanged.disconnect(h.onSource);
                h.image.statusChanged.disconnect(h.onStatus);
            }

            let lastOldClear = -1, firstNewSet = -1, both = -1;
            for (let i = 0; i < log.length; ++i) {
                const e = log[i];
                if (e.kind !== "source")
                    continue;
                state[e.name] = e.has;
                const anyOld = oldNames.some(name => state[name]), anyNew = newNames.some(name => state[name]);
                if (!e.has && oldNames.indexOf(e.name) >= 0 && !anyOld && lastOldClear < 0)
                    lastOldClear = i;
                if (e.has && newNames.indexOf(e.name) >= 0 && firstNewSet < 0)
                    firstNewSet = i;
                if (anyOld && anyNew && both < 0)
                    both = i;
            }
            const syncAfter = log.findIndex((e, i) => i > lastOldClear && e.kind === "sync");
            const swapAfter = log.findIndex((e, i) => i > syncAfter && e.kind === "swap");
            console.log("bodies: " + data.tag + ": " + log.map(e => e.kind === "source" ? e.name + (e.has ? "+" : "-")
                : e.kind === "status" ? e.name + ":" + e.status : e.kind).join(" "));
            verify(lastOldClear >= 0, "every old map source was cleared");
            verify(firstNewSet > lastOldClear, "the first new map source after the last old one was cleared");
            verify(syncAfter > lastOldClear && syncAfter < firstNewSet, "a frame was synchronised in between");
            verify(swapAfter > syncAfter && swapAfter < firstNewSet, "and swapped in between");
            compare(both, -1, "an old and a new map held a source at once");
            verify(newNames.some(name => state[name]), "a new map holds a source after the switch");
            if (other)
                verify(other.view.ready && other.view.shownBody === "earth", "the second view still shows the Earth");
        }

        // --- Pause ------------------------------------------------------------------------

        // A body change while paused: no update, no frame, the sources unchanged; the resume makes
        // the switch.
        function test_pausedSwitch() {
            const r = create(mapSet(5));
            frameWatch.target = r.window;
            waitReady(r, "earth");
            drainFrames(r.window);
            r.view.pauseRequested = true;
            verify(r.view.paused);
            wait(300);
            const updates = r.scheduler.updateCount;
            const sources = held(r, earthImages.concat(bodyImages)).join(",");
            framesSeen = 0;
            r.view.body = "jupiter";
            wait(1000);
            compare(r.scheduler.updateCount, updates, "no update while paused");
            compare(framesSeen, 0, "no frame while paused");
            compare(held(r, earthImages.concat(bodyImages)).join(","), sources, "the sources unchanged");
            compare(r.view.shownBody, "earth");
            r.view.pauseRequested = false;
            waitReady(r, "jupiter");
            compare(held(r, earthImages).length, 0);
            frameWatch.target = null;
        }

        // --- Rates ------------------------------------------------------------------------

        function test_rate_data() {
            return [
                { tag: "jupiter-sun-3840x2160", body: "jupiter", motion: "sun", w: 3840, h: 2160, set: 6 },
                { tag: "jupiter-sun-2160x3840", body: "jupiter", motion: "sun", w: 2160, h: 3840, set: 6 },
                { tag: "mars-fixed-3840x2160", body: "mars", motion: "fixed", w: 3840, h: 2160, set: 6 },
                { tag: "earth-sun-3840x2160", body: "earth", motion: "sun", w: 3840, h: 2160, set: 6 }
            ];
        }

        // The time warp makes the computed interval about 100 ms; 20 updates follow the rule (checkRate).
        function test_rate(data) {
            const zoom = Camera.VIEWS.wholeEarth.zoom * BodyLook.fit(data.body);
            const rule = (timeScale, extra) => Pacing.redrawIntervalMs(Object.assign({
                motion: data.motion, speed: Pacing.DEFAULT_ORBIT_SPEED, zoom: zoom, pitch: 0, pixelWidth: data.w, pixelHeight: data.h,
                maxFps: Pacing.DEFAULT_MAX_FPS, maxIntervalMs: Pacing.DEFAULT_MAX_INTERVAL_MS, timeScale: timeScale
            }, extra));
            const bodyArgs = data.body === "earth" ? {} : { body: data.body, timeMs: t0 };
            const timeScale = rule(1, bodyArgs) / targetInterval;
            compare(Math.round(rule(timeScale, bodyArgs)), targetInterval);
            const r = create(Object.assign({ body: data.body, motion: data.motion, timeScale: timeScale, pixelWidth: data.w,
                pixelHeight: data.h }, mapSet(data.set)));
            waitReady(r, data.body);
            drainFrames(r.window);
            // The interval the scheduler computed for its last instant, against the rule then.
            const expected = rule(timeScale, data.body === "earth" ? {} : { body: data.body, timeMs: r.scheduler.timeMs });
            verify(Math.abs(r.scheduler.intervalMs - expected) < 1e-6 * expected, "interval " + r.scheduler.intervalMs + ", rule " + expected);
            verify(Math.abs(r.scheduler.intervalMs - targetInterval) < 2, "about 100 ms: " + r.scheduler.intervalMs);
            if (data.body === "earth")
                compare(rule(timeScale, {}), Pacing.redrawIntervalMs({ motion: "sun", speed: Pacing.DEFAULT_ORBIT_SPEED, zoom: zoom, pitch: 0,
                    pixelWidth: data.w, pixelHeight: data.h, maxFps: 30, maxIntervalMs: 60000, timeScale: timeScale }));
            const run = followUpdates(r, period / targetInterval);
            console.log("bodies: rate " + data.tag + ": " + runText(run) + " (time scale " + timeScale.toFixed(1) + ")");
            checkRate(run, data.tag, t => rule(timeScale, data.body === "earth" ? {} : { body: data.body, timeMs: t }));
        }

        // --- The band term -------------------------------------------------------------------

        // The band rule at timeScale for a body, view and size (pacing.mjs bandIntervalMs).
        function bandRule(body, viewId, w, h, timeScale, on) {
            const v = Camera.VIEWS[viewId];
            return Pacing.bandIntervalMs({ body: body, bandAnimation: on, zoom: v.zoom * BodyLook.fit(body), pitch: v.pitch,
                pixelWidth: w, pixelHeight: h, maxFps: Pacing.DEFAULT_MAX_FPS, maxIntervalMs: Pacing.DEFAULT_MAX_INTERVAL_MS,
                timeScale: timeScale });
        }

        // The body rule (pacing.mjs redrawIntervalMs) at timeScale for a body and motion at timeMs.
        function bodyRule(body, motion, viewId, w, h, timeScale, timeMs, maxIntervalMs) {
            const v = Camera.VIEWS[viewId];
            return Pacing.redrawIntervalMs({ motion: motion, speed: Pacing.DEFAULT_ORBIT_SPEED, zoom: v.zoom * BodyLook.fit(body),
                pitch: v.pitch, pixelWidth: w, pixelHeight: h, maxFps: Pacing.DEFAULT_MAX_FPS,
                maxIntervalMs: maxIntervalMs === undefined ? Pacing.DEFAULT_MAX_INTERVAL_MS : maxIntervalMs, timeScale: timeScale,
                body: body, timeMs: timeMs });
        }

        function test_bandTerm_data() {
            const rows = [];
            for (const body of ["jupiter", "saturn"]) {
                for (const viewId of ["wholeEarth", "closeUp"]) {
                    for (const size of [[3840, 2160], [2160, 3840]])
                        rows.push({ tag: body + "-" + viewId + "-" + size[0] + "x" + size[1], body: body, view: viewId, w: size[0],
                            h: size[1], bands: true, scaleBody: body });
                }
            }
            // The term off, at Jupiter's Whole Earth time scale.
            rows.push({ tag: "jupiter-off", body: "jupiter", view: "wholeEarth", w: 3840, h: 2160, bands: false, scaleBody: "jupiter" });
            for (const body of ["mars", "moon", "uranus"])
                rows.push({ tag: body + "-on", body: body, view: "wholeEarth", w: 3840, h: 2160, bands: true, scaleBody: "jupiter" });
            return rows;
        }

        // The time warp makes the band term about 100 ms (scaleBody's, in that view); the interval is
        // the shorter of the band term and the body rule, and the updates the rule makes in 2 s follow it
        // (checkRate). Where it makes none, the timer is armed with it and no more frames are drawn in 2 s than
        // it allows; a late machine cannot make them more.
        function test_bandTerm(data) {
            const timeScale = bandRule(data.scaleBody, data.view, data.w, data.h, 1, true) / targetInterval;
            const r = create(Object.assign({ body: data.body, motion: "fixed", view: data.view, bandAnimation: data.bands,
                timeScale: timeScale, pixelWidth: data.w, pixelHeight: data.h }, mapSet(6)));
            waitReady(r, data.body);
            drainFrames(r.window);
            const t = r.scheduler.timeMs;
            const band = bandRule(data.body, data.view, data.w, data.h, timeScale, data.bands);
            const body = bodyRule(data.body, "fixed", data.view, data.w, data.h, timeScale, t);
            const expected = Math.min(band, body);
            const termOn = data.bands && (data.body === "jupiter" || data.body === "saturn");
            compare(isFinite(band), termOn, "the band term applies");
            if (termOn)
                verify(Math.abs(band - targetInterval) < 1e-6 * targetInterval, "the band term is 100 ms: " + band);
            verify(Math.abs(r.scheduler.intervalMs - expected) < 1e-6 * expected, "interval " + r.scheduler.intervalMs + ", rule " + expected);
            compare(findChild(r.view, "bodyEffect").flowAmt, termOn ? BodyLook.BODY_LOOK[data.body].flow.amount : 0);
            const terms = " (interval " + expected.toFixed(1) + " ms, band " + band.toFixed(1) + " ms, body " + body.toFixed(1)
                + " ms, time scale " + timeScale.toFixed(2) + ")";
            // The band term's 100 ms are not exact in floating point: 20 updates, not 19.
            const count = Math.floor(period / expected + 1e-6);
            if (count > 0) {
                const run = followUpdates(r, count);
                console.log("bodies: band term " + data.tag + ": " + runText(run) + terms);
                checkRate(run, data.tag, at => Math.min(band, bodyRule(data.body, "fixed", data.view, data.w, data.h, timeScale, at)));
                // Of one or two updates (Uranus, the term off) the last one's frame may still be in flight.
                tryVerify(() => frameSpy.count >= 1, 30000, data.tag + ": the updates are drawn");
            } else {
                const waitMs = r.scheduler.timerIntervalMs;
                verify(r.scheduler.timerRunning && waitMs <= Math.ceil(expected) && waitMs >= Math.floor(expected / 2),
                    "timer armed with " + waitMs + ", rule " + expected);
                frameSpy.target = r.window;
                frameSpy.clear();
                wait(period);
                const most = period / expected * (1 + bandHigh) + 1;
                console.log("bodies: band term " + data.tag + ": " + frameSpy.count + " frames in " + period + " ms, at most "
                    + most.toFixed(1) + ", armed wait " + waitMs + " ms" + terms);
                verify(frameSpy.count <= most, data.tag + ": " + frameSpy.count + " frames, at most " + most);
            }
        }

        // Jupiter with the band term at 100 ms: paused, no update and no frame; resumed, updates at
        // the band rate again (checkRate).
        function test_bandPaused() {
            const timeScale = bandRule("jupiter", "closeUp", 3840, 2160, 1, true) / targetInterval;
            const r = create(Object.assign({ body: "jupiter", view: "closeUp", bandAnimation: true, timeScale: timeScale,
                pixelWidth: 3840, pixelHeight: 2160 }, mapSet(6)));
            frameWatch.target = r.window;
            waitReady(r, "jupiter");
            drainFrames(r.window);
            r.view.pauseRequested = true;
            verify(r.view.paused);
            // The pause's boost(0) is a Qt.callLater: let it run before the window.
            wait(300);
            drainFrames(r.window);
            const updates = r.scheduler.updateCount;
            framesSeen = 0;
            wait(1000);
            compare(r.scheduler.updateCount, updates, "no update while paused");
            compare(framesSeen, 0, "no frame while paused");
            r.view.pauseRequested = false;
            tryVerify(() => r.scheduler.updateCount > updates, 2000, "the resume updates");
            drainFrames(r.window);
            const run = followUpdates(r, period / targetInterval);
            console.log("bodies: bands after the resume: " + runText(run));
            checkRate(run, "after the resume", at => Math.min(bandRule("jupiter", "closeUp", 3840, 2160, timeScale, true),
                bodyRule("jupiter", "fixed", "closeUp", 3840, 2160, timeScale, at)));
            frameWatch.target = null;
        }

        // A toggle while running changes the interval at the next update: off is exactly the body
        // rule, with every flow uniform at rest from frame to frame; on is the band term again.
        function test_bandToggle() {
            const timeScale = bandRule("jupiter", "closeUp", 3840, 2160, 1, true) / targetInterval;
            const r = create(Object.assign({ body: "jupiter", view: "closeUp", bandAnimation: true, timeScale: timeScale,
                pixelWidth: 3840, pixelHeight: 2160 }, mapSet(6)));
            waitReady(r, "jupiter");
            drainFrames(r.window);
            verify(Math.abs(r.scheduler.intervalMs - targetInterval) < 1e-6 * targetInterval, "on: " + r.scheduler.intervalMs);
            const effect = findChild(r.view, "bodyEffect");
            let updates = r.scheduler.updateCount;
            r.view.bandAnimation = false;
            tryVerify(() => r.scheduler.updateCount > updates, 2000, "the toggle updates");
            const off = bodyRule("jupiter", "fixed", "closeUp", 3840, 2160, timeScale, r.scheduler.timeMs);
            verify(Math.abs(r.scheduler.intervalMs - off) < 1e-6 * off, "off: " + r.scheduler.intervalMs + ", body rule " + off);
            compare(effect.flowAmt, 0);
            const flow = [effect.flowAmt, effect.flowTime, effect.vortex.x, effect.vortex.y, effect.vortex.z].join(",");
            updates = r.scheduler.updateCount;
            r.view.boost(0);
            tryVerify(() => r.scheduler.updateCount > updates, 2000);
            r.view.boost(0);
            tryVerify(() => r.scheduler.updateCount > updates + 1, 2000);
            compare([effect.flowAmt, effect.flowTime, effect.vortex.x, effect.vortex.y, effect.vortex.z].join(","), flow,
                "no flow uniform changes between frames while off");
            updates = r.scheduler.updateCount;
            r.view.bandAnimation = true;
            tryVerify(() => r.scheduler.updateCount > updates, 2000);
            verify(Math.abs(r.scheduler.intervalMs - bandRule("jupiter", "closeUp", 3840, 2160, timeScale, true)) < 1e-6 * targetInterval,
                "on again: " + r.scheduler.intervalMs);
            compare(effect.flowAmt, BodyLook.BODY_LOOK.jupiter.flow.amount);
        }

        // --- As seen from the Earth ------------------------------------------------------------

        function test_fromEarthRate_data() {
            return [{ tag: "jupiter", body: "jupiter" }, { tag: "moon", body: "moon" }];
        }

        // The time warp makes the fromEarth rule about 100 ms (computed without the interval's upper
        // bound). Every update has the rule's interval at its instant and arms the next one with at most
        // that, shortened by its own lateness; the updates do not exceed the rule's rate over the
        // time that passed, and each has its frame.
        function test_fromEarthRate(data) {
            const timeScale = bodyRule(data.body, "fromEarth", "wholeEarth", 3840, 2160, 1, t0, 1e12) / targetInterval;
            compare(Math.round(bodyRule(data.body, "fromEarth", "wholeEarth", 3840, 2160, timeScale, t0)), targetInterval);
            const r = create(Object.assign({ body: data.body, motion: "fromEarth", timeScale: timeScale, pixelWidth: 3840,
                pixelHeight: 2160 }, mapSet(6)));
            waitReady(r, data.body);
            drainFrames(r.window);
            compare(r.scheduler.effectiveMotion, "fromEarth");
            const run = followUpdates(r, period / targetInterval);
            const shortest = Math.min(...run.records.map(u => u.intervalMs));
            const most = run.elapsedMs / shortest + 1;
            console.log("bodies: fromEarth rate " + data.tag + ": " + run.updates + " updates and " + run.frames + " frames in "
                + run.elapsedMs + " ms, at most " + most.toFixed(1) + " updates (time scale " + timeScale.toFixed(1) + "), armed waits "
                + Math.min(...run.records.map(u => u.waitMs)) + " to " + Math.max(...run.records.map(u => u.waitMs)) + " ms");
            run.records.forEach((u, i) => {
                const rule = bodyRule(data.body, "fromEarth", "wholeEarth", 3840, 2160, timeScale, u.armedAt);
                verify(Math.abs(u.intervalMs - rule) < 1e-6 * rule, "update " + (i + 1) + ": interval " + u.intervalMs + ", rule " + rule);
                verify(u.waitMs <= Math.ceil(rule) && u.waitMs >= Math.floor(rule / 2),
                    "update " + (i + 1) + ": timer armed with " + u.waitMs + ", rule " + rule);
            });
            compare(run.updates, run.records.length, "every update requests one frame");
            verify(run.updates <= most, data.tag + ": " + run.updates + " updates in " + run.elapsedMs + " ms exceed the rule");
            verify(Math.abs(run.frames - run.updates) <= 2, data.tag + ": " + run.frames + " frames, " + run.updates + " updates");
        }

        // --- Earth-only parts --------------------------------------------------------------

        // With the night sky on, the Earth's view has its Moon and planets; another body's has none.
        function test_skyBodiesOff() {
            const r = create(Object.assign({ nightSky: true }, mapSet(7)));
            waitReady(r, "earth");
            tryVerify(() => findChild(r.view, "nightSky") !== null && findChild(r.view, "skyBodies") !== null, 10000,
                "the Earth's night sky has its Moon and planets");
            r.view.body = "mars";
            waitReady(r, "mars");
            tryVerify(() => findChild(r.view, "skyBodies") === null, 5000, "no Moon and planets in the sky of Mars");
            verify(findChild(r.view, "nightSky") !== null, "the stars stay");
            compare(r.view.lunarShadow, null);
        }

        // During the total solar eclipse of 2024-04-08 (greatest at 18:17 UTC), Mars's interval is the
        // body rule's: no eclipse term. The Earth's Close-up over the shadow at the same instant has it.
        function test_noEclipseTerm() {
            const t = Date.UTC(2024, 3, 8, 18, 17, 0);
            const common = { clockStart: t, timeScale: 1, solarEclipse: true, view: "closeUp", pixelWidth: 3840, pixelHeight: 2160 };
            const mars = create(Object.assign({ body: "mars" }, common, mapSet(8)));
            waitReady(mars, "mars");
            mars.view.boost(0);
            const marsUpdates = mars.scheduler.updateCount;
            tryVerify(() => mars.scheduler.updateCount > marsUpdates, 5000);
            const rule = (body, timeMs) => Pacing.redrawIntervalMs(Object.assign({ motion: "fixed", speed: Pacing.DEFAULT_ORBIT_SPEED,
                zoom: Camera.VIEWS.closeUp.zoom, pitch: Camera.VIEWS.closeUp.pitch, pixelWidth: 3840, pixelHeight: 2160,
                maxFps: Pacing.DEFAULT_MAX_FPS, maxIntervalMs: Pacing.DEFAULT_MAX_INTERVAL_MS, timeScale: 1 },
                body === "earth" ? {} : { body: body, timeMs: timeMs }));
            const expected = rule("mars", mars.scheduler.timeMs);
            verify(Math.abs(mars.scheduler.intervalMs - expected) < 1e-6 * expected,
                "Mars: interval " + mars.scheduler.intervalMs + ", body rule " + expected);
            const earth = create(Object.assign({ lat: 10, lon: -104 }, common, mapSet(9)));
            waitReady(earth, "earth");
            const globe = rule("earth");
            console.log("bodies: eclipse instant: Mars " + mars.scheduler.intervalMs.toFixed(1) + " ms (rule " + expected.toFixed(1)
                + "), Earth " + earth.scheduler.intervalMs.toFixed(1) + " ms (globe rule " + globe.toFixed(1) + ")");
            verify(earth.scheduler.intervalMs < globe, "the Earth's view has the eclipse term");
        }
    }
}
