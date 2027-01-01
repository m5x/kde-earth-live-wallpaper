// SPDX-License-Identifier: MIT
// Headless tests of the info line through the assembled WallpaperView (build/package, see
// tools/build.sh) under Mesa llvmpipe on Xvfb (tools/pacing-test.sh, which sets TZ=UTC; the gate
// environment sets LANG=C.UTF-8). The configuration is a plain JavaScript object with the cloud
// mode off unless stated and Prague (50.09, 14.42) as the chosen place:
// - content at a fixed instant and place, the live-clouds note, the default place's name and a
//   German locale;
// - one change per minute, on the minute, and the scheduler's updates per simulated minute;
// - zero cost when the line is off and while the view is paused;
// - updates and frames per simulated minute with the line on and off at three screen sizes;
// - the next visible pass of the ISS: its text, the note of an ISS view on the fallback orbit, and the
//   search for it: one for each reason, inside updates that are made anyway, none while paused or off;
// - the number of minutes until the pass and its unit on one visual line at every screen width;
// - the line's place in the area that Plasma's panels leave free (WallpaperView freeArea, which main.qml reads from
//   Plasma and these tests set themselves): for panels at each edge and for areas that are unset, empty, larger
//   than the wallpaper or outside it, following every change, wrapped on a portrait screen, and without an update
//   of the scheduler;
// - screenshots of the wallpaper with the line (landscape and portrait), also with a pass of the ISS, in
//   build/screenshots/, each waited for by its frame.
// The ISS cases take their elements from tests/node/fixtures/iss-reference.mjs through
// issElementsOverride, set before the ISS is switched on, so that no request for them is ever started;
// issUrl is a closed loopback port.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/pacing.mjs" as Pacing
import "../../build/package/contents/ui/aurora.mjs" as Aurora
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/issorbit.mjs" as OrbitAgent
import "../node/fixtures/iss-reference.mjs" as Reference

Item {
    id: root

    width: 192
    height: 108

    Component {
        id: mirrorComponent

        TextEdit {
            textFormat: TextEdit.PlainText
            wrapMode: TextEdit.WordWrap
            padding: 0
            textMargin: 0
        }
    }

    TestCase {
        id: testCase

        name: "InfoLine"
        when: windowShown

        // 2026-03-20 14:05:30 UTC and the next minute boundary.
        readonly property real instant: Date.UTC(2026, 2, 20, 14, 5, 30)
        readonly property real boundary: Date.UTC(2026, 2, 20, 14, 6, 0)
        // The line at `instant` in Prague under the C locale and UTC (Node: astronomy.mjs
        // subsolarOfDate at 14:05:00 gives latitude −0.0097°, longitude −29.392°).
        readonly property string expectedLine: "Prague  ·  20 03 2026 14:05  ·  Sun overhead at 0.0° N, 29.4° W"
        // Band of the update counts, as in tst_pacing.qml.
        readonly property real bandLow: 0.2
        readonly property real bandHigh: 0.1
        // How late after its boundary a text change may come, real milliseconds.
        readonly property real lateToleranceMs: 150

        // The ISS's elements, another set of the same week, and elements more than 14 days before every
        // instant used here.
        readonly property var elements: Reference.ELEMENT_SETS.find(s => s.source === "celestrak-1.raw").elements
        readonly property var otherElements: Reference.ELEMENT_SETS[0].elements
        readonly property var oldElements: Object.assign({}, elements, { epochMs: Date.UTC(2026, 11, 1) })
        // Prague's first pass from these elements lasts from 2026-12-23 04:54:39 to 04:58:15.
        readonly property real beforePass: Date.UTC(2026, 11, 23, 4, 49, 30)
        readonly property real afterPass: Date.UTC(2026, 11, 23, 5, 0, 30)
        readonly property string passText: "ISS visible from Prague: in 5\u00a0min, up to 66° high"

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        // --- Helpers ------------------------------------------------------------------

        // A standalone InfoLine from the assembled package.
        function createLine(props) {
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/InfoLine.qml"));
            compare(component.status, Component.Ready, "InfoLine.qml failed to load: " + component.errorString());
            const line = createTemporaryObject(component, root, props);
            verify(line, "InfoLine could not be instantiated");
            return line;
        }

        // The live clouds, the Sun's live image, the auroras and the ISS off: no view may reach the live
        // cloud server, NASA's SDO server, NOAA's SWPC server or CelesTrak.
        function config(entries) {
            return Object.assign({ Clouds: "off", SunLiveImage: false, NightSky: false, Auroras: false, Iss: false,
                PlaceChosen: true, PlaceName: "Prague", PlaceLatitude: 50.09, PlaceLongitude: 14.42 }, entries);
        }

        function create(configuration, parentItem) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const parent = parentItem ? parentItem : root;
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/WallpaperView.qml"));
            compare(component.status, Component.Ready, "WallpaperView.qml failed to load: " + component.errorString());
            const wallpaper = createTemporaryObject(component, parent,
                { width: parent.width, height: parent.height, configuration: configuration, issUrl: "http://127.0.0.1:9/no-celestrak" });
            verify(wallpaper, "WallpaperView could not be instantiated");
            const view = findChild(wallpaper, "earthView");
            verify(view, "EarthView 'earthView' not found");
            const scheduler = findChild(view, "redrawScheduler");
            const loader = findChild(wallpaper, "infoLineLoader");
            verify(loader, "infoLineLoader not found");
            return { wallpaper: wallpaper, view: view, scheduler: scheduler, loader: loader };
        }

        function waitReady(r) {
            frameSpy.target = r.view.Window.window;
            tryVerify(() => r.view.ready, 30000, "the view did not become ready");
        }

        // Sets the clock and waits for the update at the new instant.
        function setClock(r, start, scale) {
            r.view.timeScale = scale;
            r.view.clockStart = start;
            tryVerify(() => r.scheduler.timeMs >= start && r.scheduler.timeMs < start + 60000 * Math.max(scale, 1),
                5000, "no update at the new clock");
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
        // quiet period alone does not show that, because the first frame with the line's text
        // can take longer than the period while the render thread prepares the text's pipelines.
        // With request, a function that makes the scene graph draw a frame itself, that frame is
        // waited for and no other one is asked for.
        function drainFrames(window, request) {
            let synced = false;
            let swapped = false;
            const onSync = () => { synced = true; };
            const onSwap = () => { if (synced) swapped = true; };
            window.afterSynchronizing.connect(onSync);
            window.frameSwapped.connect(onSwap);
            if (request)
                request();
            else
                window.update();
            tryVerify(() => swapped, 30000, "the requested frame was not swapped");
            window.afterSynchronizing.disconnect(onSync);
            window.frameSwapped.disconnect(onSwap);
        }

        // The wallpaper with the line and the ISS on (and the entries), its clock standing at clock, once the
        // globe is shown and every frame requested so far has been swapped. The elements are set before the
        // ISS is switched on.
        function createIss(entries, clock, elementSet, parentItem) {
            const on = Object.assign({ InfoLine: true, Iss: true }, entries);
            const r = create(config(Object.assign({}, on, { View: "wholeEarth", Iss: false })), parentItem);
            r.view.issElementsOverride = elementSet === undefined ? elements : elementSet;
            setClock(r, clock, 0);
            waitReady(r);
            compare(r.view.issPass, null, "no pass while the ISS is off");
            compare(r.view.issPassSearchCount, 0, "no search while the ISS is off");
            configure(r, on);
            tryVerify(() => r.view.issElements !== null, 5000, "the elements were not committed");
            tryVerify(() => r.view.shownIssView === r.view.issView, 5000, "the view chosen is not shown");
            drainFrames(r.view.Window.window);
            settle(200);
            return r;
        }

        function configure(r, entries) {
            r.wallpaper.configuration = config(entries);
        }

        // The line's items after the sub-solar point.
        function issText(r) {
            return findChild(r.wallpaper, "infoLine").text.split("  ·  ").slice(3).join("  ·  ");
        }

        // What change() costs with the clock standing still: the updates, frames and searches. Waits for the
        // first update and the first frame, however long they take, then for more in a quiet window. With
        // expectFrame, a frame without an update, it waits for the frame only. With nothing expected there is
        // only the quiet window.
        function costOf(r, change, expectUpdate, expectFrame) {
            drainFrames(r.view.Window.window);
            settle(100);
            const updates = r.scheduler.updateCount, searches = r.view.issPassSearchCount;
            frameSpy.clear();
            change();
            if (expectUpdate)
                tryVerify(() => r.scheduler.updateCount > updates && frameSpy.count > 0, 30000, "no update or no frame");
            else if (expectFrame)
                tryVerify(() => frameSpy.count > 0, 30000, "no frame");
            wait(400);
            return { updates: r.scheduler.updateCount - updates, frames: frameSpy.count, searches: r.view.issPassSearchCount - searches };
        }

        function compareCost(cost, updates, frames, searches, what) {
            compare(JSON.stringify(cost), JSON.stringify({ updates: updates, frames: frames, searches: searches }), what);
        }

        function inBand(count, expected) {
            return count >= expected * (1 - bandLow) - 1 && count <= expected * (1 + bandHigh) + 1;
        }

        // Records the scheduler's updates (their instants and the timer interval armed before
        // each) and the line's text changes until the clock passes `until`, and the real time when
        // recording started.
        function record(r, line, until, timeoutMs) {
            const rec = { updates: [], armed: [], changes: [], startReal: Date.now() };
            const onFrame = () => {
                rec.updates.push(r.scheduler.timeMs);
                rec.armed.push(r.scheduler.timerIntervalMs);
            };
            const onText = () => rec.changes.push({ text: line ? line.text : "", timeMs: r.scheduler.timeMs });
            r.scheduler.frameRequested.connect(onFrame);
            if (line)
                line.textChanged.connect(onText);
            frameSpy.clear();
            tryVerify(() => r.scheduler.timeMs >= until, timeoutMs, "the clock did not reach the end of the window");
            rec.frames = frameSpy.count;
            r.scheduler.frameRequested.disconnect(onFrame);
            if (line)
                line.textChanged.disconnect(onText);
            return rec;
        }

        function perMinute(instants, firstMinute, minutes) {
            const counts = [];
            for (let m = 0; m < minutes; ++m) {
                const start = firstMinute + m * 60000;
                counts.push(instants.filter((t) => t >= start && t < start + 60000).length);
            }
            return counts;
        }

        function localPath(relative) {
            return decodeURIComponent(Qt.resolvedUrl(relative).toString().replace(/^file:\/\//, ""));
        }

        // --- Content --------------------------------------------------------------------

        function test_contentAtFixedInstant() {
            const r = create(config({ InfoLine: true }));
            verify(r.view.minuteTicks, "the info line switches the minute ticks on");
            setClock(r, instant, 0);
            const line = findChild(r.wallpaper, "infoLine");
            verify(line, "the info line is loaded while switched on");
            compare(r.scheduler.minuteMs, Date.UTC(2026, 2, 20, 14, 5, 0));
            compare(line.text, expectedLine);
            verify(!/\d\d:\d\d:\d\d/.test(line.text), "to the minute, no seconds: " + line.text);
            const label = findChild(line, "infoLineText");
            compare(label.text, line.text);
            verify(label.visible && label.height > 0);
        }

        // The Sun: its name, the date and time and its distance from the Earth (Node: astronomy.mjs
        // earthSunDistanceAu at 14:05:00 gives 0.99587 AU); no place, no sub-solar point, no notices.
        function test_sunContentAtFixedInstant() {
            const r = create(config({ InfoLine: true, Body: "sun" }));
            setClock(r, instant, 0);
            const line = findChild(r.wallpaper, "infoLine");
            verify(line, "the info line is loaded while switched on");
            compare(r.view.shownBody, "sun");
            compare(line.text, "Sun  ·  20 03 2026 14:05  ·  1.00 AU from the Earth");
            const minute = Date.UTC(2026, 2, 20, 14, 5, 0);
            const standalone = createLine({ placeName: "Prague", placeSource: "chosen", minuteMs: minute, liveCloudsShown: true, body: "sun" });
            compare(standalone.text, "Sun  ·  20 03 2026 14:05  ·  1.00 AU from the Earth");
            const perihelion = createLine({ minuteMs: Date.UTC(2026, 0, 3, 17, 0), body: "sun" });
            compare(perihelion.text, "Sun  ·  3 01 2026 17:00  ·  0.98 AU from the Earth");
            const german = createLine({ minuteMs: Date.UTC(2026, 6, 6, 12, 0), body: "sun", locale: Qt.locale("de_DE") });
            compare(german.text, "Sun  ·  06.07.26 12:00  ·  1,02 AU from the Earth");
            // NASA's live image of the Sun shown: upstream's name, switching with the input.
            const live = createLine({ minuteMs: minute, body: "sun", sunLiveImageShown: true });
            compare(live.text, "Sun (live image: NASA SDO)  ·  20 03 2026 14:05  ·  1.00 AU from the Earth");
            live.sunLiveImageShown = false;
            compare(live.text, "Sun  ·  20 03 2026 14:05  ·  1.00 AU from the Earth");
            const mars = createLine({ minuteMs: minute, body: "mars", sunLiveImageShown: true });
            verify(mars.text.indexOf("Mars  ·  ") === 0, mars.text);
        }

        function test_liveCloudsPlaceAndLocale() {
            const minute = Date.UTC(2026, 2, 20, 14, 5, 0);
            const live = createLine({ placeName: "Prague", placeSource: "chosen", minuteMs: minute, liveCloudsShown: true });
            compare(live.text, expectedLine + "  ·  Live clouds");
            const fallback = createLine({ placeName: "", placeSource: "fallback", minuteMs: minute });
            compare(fallback.text, "Prague Castle  ·  20 03 2026 14:05  ·  Sun overhead at 0.0° N, 29.4° W");
            const derived = createLine({ placeName: "Mexico City", placeSource: "timezone", minuteMs: minute });
            verify(derived.text.indexOf("Mexico City  ·  ") === 0, derived.text);
            const german = createLine({ placeName: "Prague", placeSource: "chosen", minuteMs: minute, locale: Qt.locale("de_DE") });
            compare(german.text, "Prague  ·  20.03.26 14:05  ·  Sun overhead at 0,0° N, 29,4° W");
            const empty = createLine({ placeName: "Prague" });
            compare(empty.text, "", "no text before the first minute");
        }

        // --- Timing -----------------------------------------------------------------------

        function test_oneChangePerMinute_data() {
            return [{ tag: "fixed", motion: "fixed", body: "earth" }, { tag: "orbit", motion: "orbit", body: "earth" },
                { tag: "sun fixed", motion: "fixed", body: "sun" }];
        }

        function test_oneChangePerMinute(data) {
            const r = create(config({ InfoLine: true, Motion: data.motion, Body: data.body }));
            r.view.pixelWidth = 3840;
            r.view.pixelHeight = 2160;
            waitReady(r);
            const window = r.view.Window.window;
            // The window starts from a clock frozen at its start once every frame requested so far
            // has been swapped: on a loaded host the first frame drawing the decoded maps can hold
            // the render thread for longer than the 667 ms to the first boundary, and any update
            // meanwhile blocks the GUI thread in its next sync behind that frame, so the boundary's
            // timer cannot fire.
            setClock(r, boundary - 20000, 0);
            frameSpy.clear();
            const drainStart = Date.now();
            drainFrames(window);
            const drainedFrames = frameSpy.count;
            const drainedMs = Date.now() - drainStart;
            // Every update and every swapped frame from starting the clock, for the diagnostic line.
            const updates = [];
            const onUpdate = () => updates.push({ t: r.scheduler.timeMs, real: Date.now(), armed: r.scheduler.timerIntervalMs });
            const swaps = [];
            const onSwap = () => swaps.push(Date.now());
            r.scheduler.frameRequested.connect(onUpdate);
            window.frameSwapped.connect(onSwap);
            // One simulated minute lasts 2 s; the clock continues from the frozen instant.
            const scale = 30;
            const updatesBefore = r.scheduler.updateCount;
            const setReal = Date.now();
            r.view.timeScale = scale;
            tryVerify(() => r.scheduler.updateCount > updatesBefore, 5000, "no update when the clock started");
            const line = findChild(r.wallpaper, "infoLine");
            const minutes = 5;
            const rec = record(r, line, boundary + (minutes - 1) * 60000 + 30000, 20000);
            r.scheduler.frameRequested.disconnect(onUpdate);
            window.frameSwapped.disconnect(onSwap);
            // Per boundary: [the change's lateness (real ms), real ms after starting the clock of
            // the boundary's update and of the update before it, the timer interval armed before
            // the boundary's update (ms), real ms between the two updates].
            const perBoundary = [];
            let firstBoundaryReal = Infinity;
            for (let k = 0; k < minutes && k < rec.changes.length; ++k) {
                const b = boundary + k * 60000;
                const i = updates.findIndex((u) => u.t === rec.changes[k].timeMs);
                if (i < 0) {
                    perBoundary.push("[" + ((rec.changes[k].timeMs - b) / scale).toFixed(1) + ",?]");
                    continue;
                }
                if (k === 0)
                    firstBoundaryReal = updates[i].real;
                const prev = i > 0 ? updates[i - 1] : null;
                perBoundary.push("[" + ((rec.changes[k].timeMs - b) / scale).toFixed(1) + "," + (updates[i].real - setReal) + ","
                    + (prev ? prev.real - setReal : "-") + "," + updates[i].armed + "," + (prev ? updates[i].real - prev.real : "-") + "]");
            }
            console.log("infoline-change-diag: " + data.tag + " drained " + drainedFrames + " frames in " + drainedMs
                + " real ms; first frame swapped +" + (swaps.length > 0 ? swaps[0] - setReal : "-")
                + " real ms after starting the clock, " + swaps.filter((s) => s < firstBoundaryReal).length
                + " frames swapped before the first boundary; boundaries: " + perBoundary.join(" "));
            const intervalSim = r.scheduler.intervalMs * scale;
            const expected = Pacing.framesPerMinuteWithMinuteTicks(intervalSim);
            const counts = perMinute(rec.updates, boundary, minutes - 1);
            console.log("infoline: " + data.tag + " interval " + intervalSim.toFixed(0) + " sim ms, updates per simulated minute "
                + counts.join(",") + " (computed " + expected + "), text changes " + rec.changes.length + ", frames "
                + rec.frames + " in " + minutes + " boundaries");
            compare(rec.changes.length, minutes, "one text change per boundary: " + JSON.stringify(rec.changes));
            for (let k = 0; k < minutes; ++k) {
                const b = boundary + k * 60000;
                const change = rec.changes[k];
                verify(change.timeMs >= b, "change " + k + " at " + change.timeMs + " before its boundary " + b);
                verify(change.timeMs <= b + lateToleranceMs * scale,
                    "change " + k + " " + (change.timeMs - b) / scale + " real ms after its boundary");
                const hhmm = Qt.formatDateTime(new Date(b), "HH:mm");
                verify(change.text.indexOf(" " + hhmm + "  ·  ") > 0, change.text);
            }
            if (data.motion === "fixed") {
                for (const c of counts)
                    verify(Math.abs(c - expected) <= 1, "updates per simulated minute " + counts + ", computed " + expected);
            } else {
                for (const c of counts)
                    verify(inBand(c, expected), "orbit updates per simulated minute " + counts + ", computed " + expected);
            }
        }

        function test_zeroCostWhenOff() {
            const r = create(config({ InfoLine: false }));
            compare(r.loader.active, false);
            compare(r.loader.item, null, "no info line object exists");
            verify(!r.view.minuteTicks);
            r.view.pixelWidth = 1920;
            r.view.pixelHeight = 1080;
            waitReady(r);
            const scale = 60;
            setClock(r, boundary - 10000, scale);
            verify(isNaN(r.scheduler.minuteMs), "minuteMs is NaN while the line is off");
            const minutes = 4;
            const rec = record(r, null, boundary + minutes * 60000, 20000);
            const interval = r.scheduler.intervalMs;
            // Every timer arming after the first recorded update is the regular interval (at
            // most shortened by half for lateness), never a minute boundary.
            for (let i = 1; i < rec.armed.length; ++i) {
                verify(rec.armed[i] >= Math.ceil(interval / 2) && rec.armed[i] <= Math.ceil(interval),
                    "armed " + rec.armed[i] + " ms, interval " + interval.toFixed(1) + " ms");
            }
            const expected = minutes * 60000 / (interval * scale) + 10000 / (interval * scale);
            console.log("infoline: off, 1920x1080, " + rec.updates.length + " updates in " + (minutes * 60 + 10)
                + " simulated s (computed " + expected.toFixed(2) + " without the line, "
                + (minutes * Pacing.framesPerMinuteWithMinuteTicks(interval * scale)) + " with it)");
            verify(inBand(rec.updates.length, expected), "updates " + rec.updates.length + ", computed " + expected);
            verify(isNaN(r.scheduler.minuteMs));
        }

        function test_zeroCostWhilePaused() {
            const r = create(config({ InfoLine: true }));
            r.view.pixelWidth = 3840;
            r.view.pixelHeight = 2160;
            waitReady(r);
            const scale = 60;
            setClock(r, boundary - 10000, scale);
            const line = findChild(r.wallpaper, "infoLine");
            r.view.pauseRequested = true;
            verify(!r.scheduler.timerRunning, "no timer runs while paused");
            drainFrames(r.view.Window.window);
            settle(200);
            let changes = 0;
            const onText = () => ++changes;
            line.textChanged.connect(onText);
            const updatesBefore = r.scheduler.updateCount;
            frameSpy.clear();
            wait(3000); // 3 simulated minutes
            compare(frameSpy.count, 0, "no frame while paused");
            compare(r.scheduler.updateCount, updatesBefore, "no update while paused");
            compare(changes, 0, "no text change while paused");
            verify(!r.scheduler.timerRunning);
            r.view.pauseRequested = false;
            compare(r.scheduler.updateCount, updatesBefore + 1, "exactly one update on resume");
            line.textChanged.disconnect(onText);
            const minute = Pacing.minuteFloor(r.scheduler.timeMs);
            compare(r.scheduler.minuteMs, minute);
            verify(line.text.indexOf(" " + Qt.formatDateTime(new Date(minute), "HH:mm") + "  ·  ") > 0,
                "the line shows the current minute: " + line.text);
            verify(r.scheduler.timerRunning);
        }

        function test_framesPerMinuteMeasured_data() {
            const rows = [];
            for (const res of [{ w: 1920, h: 1080 }, { w: 3840, h: 2160 }, { w: 2160, h: 3840 }]) {
                for (const on of [true, false])
                    rows.push({ tag: res.w + "x" + res.h + (on ? " on" : " off"), w: res.w, h: res.h, on: on });
            }
            return rows;
        }

        // Counts the scheduler's updates over five whole simulated minutes. The first frame after
        // the view becomes ready draws the decoded maps for the first time; on a loaded host it can
        // keep the render thread busy, and the GUI thread waiting for its next sync, for seconds,
        // while the clock runs on at 60 times real time and no timer fires. Recording therefore
        // starts only once that frame and the frame of the update at the new clock have been
        // swapped, and the counted minutes start at the first minute boundary after that.
        // Updates the scheduler owes inside those minutes are still all counted.
        function test_framesPerMinuteMeasured(data) {
            const r = create(config({ InfoLine: data.on }));
            r.view.pixelWidth = data.w;
            r.view.pixelHeight = data.h;
            waitReady(r);
            const window = r.view.Window.window;
            const readyReal = Date.now();
            drainFrames(window);
            const drainedMs = Date.now() - readyReal;
            const scale = 60;
            const diag = [];
            const onDiag = () => diag.push({ t: r.scheduler.timeMs, real: Date.now(), armed: r.scheduler.timerIntervalMs });
            r.scheduler.frameRequested.connect(onDiag);
            const setReal = Date.now();
            setClock(r, boundary - 30000, scale);
            drainFrames(window);
            const minutes = 5;
            const windowStart = Pacing.minuteFloor(r.scheduler.now()) + 60000;
            const windowEnd = windowStart + minutes * 60000;
            // Swapped frames of the updates inside the counted minutes.
            let frames = 0;
            const onSwap = () => {
                if (r.scheduler.timeMs >= windowStart && r.scheduler.timeMs < windowEnd)
                    ++frames;
            };
            window.frameSwapped.connect(onSwap);
            const rec = record(r, null, windowEnd, 20000);
            window.frameSwapped.disconnect(onSwap);
            r.scheduler.frameRequested.disconnect(onDiag);
            // Every update from setting the clock: [simulated s from the first counted minute, real
            // ms since setting the clock, timer interval armed before it (ms), real ms since the
            // previous update].
            console.log("infoline-fpm-diag: " + data.w + "x" + data.h + " " + (data.on ? "on" : "off") + " interval "
                + r.scheduler.intervalMs.toFixed(1) + " real ms; first frame after ready drained in " + drainedMs
                + " real ms; recording from +" + (rec.startReal - setReal)
                + " real ms after setting the clock, counted from " + Qt.formatDateTime(new Date(windowStart), "HH:mm")
                + "; updates: " + diag.map((u, i) => "[" + ((u.t - windowStart) / 1000).toFixed(1) + "," + (u.real - setReal) + ","
                    + u.armed + "," + (i > 0 ? u.real - diag[i - 1].real : "-") + "]").join(" "));
            const intervalSim = r.scheduler.intervalMs * scale;
            const computed = data.on ? Pacing.framesPerMinuteWithMinuteTicks(intervalSim) : Pacing.framesPerMinute(intervalSim);
            const updates = perMinute(rec.updates, windowStart, minutes);
            const total = updates.reduce((a, b) => a + b, 0);
            console.log("infoline-fpm: " + data.w + "x" + data.h + " info line " + (data.on ? "on" : "off")
                + " computed " + computed.toFixed(3) + " per minute, measured updates " + (total / minutes).toFixed(2)
                + " per simulated minute (" + updates.join(",") + "), swapped frames "
                + (frames / minutes).toFixed(2) + " per simulated minute");
            verify(inBand(total, computed * minutes), "updates " + total + " in " + minutes + " minutes, computed " + computed);
        }

        // --- The next visible pass of the ISS -------------------------------------------------------

        function test_issPassContent() {
            const r = createIss({}, beforePass);
            compare(issText(r), passText);
            compare(new Date(r.view.issPass.startMs).toISOString().slice(0, 19), "2026-12-23T04:54:39");
            const cases = [
                [Date.UTC(2026, 11, 23, 4, 56, 30), "ISS visible from Prague: now, up to 66° high"],
                [Date.UTC(2026, 11, 23, 1, 0, 0), "ISS visible from Prague: 04:54, up to 66° high"],
                [Date.UTC(2026, 11, 22, 20, 0, 0), "ISS visible from Prague: Wed 04:54, up to 66° high"],
                [afterPass, "ISS visible from Prague: Thu 04:08, up to 26° high"]
            ];
            for (const [clock, text] of cases) {
                setClock(r, clock, 0);
                compare(issText(r), text, new Date(clock).toISOString());
            }
            setClock(r, beforePass, 0);
            configure(r, { InfoLine: true, Iss: true, PlaceName: "" });
            compare(findChild(r.wallpaper, "infoLine").text.split("  ·  ").slice(2).join("  ·  "),
                "ISS visible from your place: in 5\u00a0min, up to 66° high", "a place without a name");
        }

        // The number of minutes and its unit stand on one visual line at every width of the screen. Text does not
        // tell the line of a character, so a TextEdit that breaks the lines alike stands in for the label.
        function test_issMinutesStayTogether_data() {
            const at = (hour, minute) => Date.UTC(2026, 11, 23, hour, minute);
            return [
                { tag: "5 minutes over Prague", minute: at(4, 49), place: "Prague", number: "5" },
                { tag: "1 minute over Prague", minute: at(4, 53), place: "Prague", number: "1" },
                { tag: "59 minutes over Prague", minute: at(3, 55), place: "Prague", number: "59" },
                { tag: "5 minutes, a long place name", minute: at(4, 49),
                    place: "Llanfairpwllgwyngyllgogerychwyrndrobwllllantysiliogogoch", number: "5" },
                { tag: "5 minutes, no place name", minute: at(4, 49), place: "", number: "5" }
            ];
        }

        function test_issMinutesStayTogether(data) {
            const line = createLine({ placeName: data.place, placeSource: "chosen", minuteMs: data.minute, width: 720,
                issPass: { startMs: Date.UTC(2026, 11, 23, 4, 54, 39), endMs: Date.UTC(2026, 11, 23, 4, 58, 15), maxElevation: 66 } });
            const label = findChild(line, "infoLineText");
            const match = /in (\d+)\smin/.exec(label.text);
            verify(match, "minutes in the line: " + label.text);
            compare(match[1], data.number);
            verify(label.lineCount > 1, "the line wraps on a screen 720 px wide");
            const numberAt = match.index + "in ".length, unitAt = match.index + match[0].length - "min".length;
            const mirror = createTemporaryObject(mirrorComponent, root, { font: label.font, text: label.text, width: label.width });
            const otherBreaks = [], apart = [];
            for (let width = 1400; width >= 240; --width) {
                line.width = width;
                mirror.width = label.width;
                if (mirror.lineCount !== label.lineCount)
                    otherBreaks.push(width);
                if (mirror.positionToRectangle(numberAt).y !== mirror.positionToRectangle(unitAt).y)
                    apart.push(width);
            }
            compare(otherBreaks.join(" "), "", "screen widths at which the TextEdit has another number of lines");
            compare(apart.join(" "), "", "screen widths at which the number and its unit are on different lines");
        }

        function test_issNoPassInThreeDays() {
            const r = createIss({ PlaceName: "Singapore", PlaceLatitude: 1.29, PlaceLongitude: 103.85 }, Date.UTC(2026, 11, 22, 14));
            compare(r.view.issPass, null);
            compare(r.view.issPassSearchCount, 1);
            compare(issText(r), "");
            // Without a result the search is repeated 6 hours later, inside the update the clock's change makes.
            compareCost(costOf(r, () => { r.view.clockStart = Date.UTC(2026, 11, 22, 19, 59, 30); }, true), 1, 1, 0, "before 6 hours");
            compareCost(costOf(r, () => { r.view.clockStart = Date.UTC(2026, 11, 22, 20); }, true), 1, 1, 1, "after 6 hours");
            compare(r.view.issPass, null);
        }

        // Each reason to search costs the update and the frame its change costs without a search.
        function test_issSearchAddsNoUpdateAndNoFrame() {
            const r = createIss({}, beforePass);
            compare(r.view.issPassSearchCount, 1, "one search for the first pass");
            const clock = (instant) => costOf(r, () => { r.view.clockStart = instant; }, true);
            const orbit = (set) => costOf(r, () => { r.view.issElementsOverride = set; }, true);
            compareCost(clock(beforePass + 60000), 1, 1, 0, "a minute later");
            compareCost(clock(beforePass + 30000), 1, 1, 0, "the clock moved back to after the search");
            compareCost(clock(beforePass - 60000), 1, 1, 1, "the clock moved back to before the search");
            compareCost(clock(afterPass), 1, 1, 1, "the pass has ended");
            compareCost(orbit(Object.assign({}, elements)), 1, 1, 0, "the same elements again");
            compareCost(orbit(otherElements), 1, 1, 1, "new elements");
            verify(r.view.issPass.startMs > afterPass, "the pass is the next one");
        }

        function test_issSearchForAPlace() {
            const r = createIss({ View: "earthMoon" }, beforePass);
            const moved = { InfoLine: true, Iss: true, PlaceLatitude: 48.2, PlaceLongitude: 16.37 };
            compare(r.view.issPassSearchCount, 1);
            compareCost(costOf(r, () => configure(r, Object.assign({ View: "earthMoon" }, moved)), false), 0, 0, 0,
                "a place asks for nothing in Earth & Moon");
            compareCost(costOf(r, () => { r.view.clockStart = beforePass + 60000; }, true), 1, 1, 1, "the next update searches");
            compareCost(costOf(r, () => { r.view.clockStart = beforePass + 120000; }, true), 1, 1, 0, "the one after it does not");
            // In Whole Earth the camera flies to the place: one search, however many updates the flight makes.
            configure(r, moved);
            tryVerify(() => r.view.issPassSearchCount === 2 && !r.view.earthMoon && !r.view.flying && r.view.ready, 5000);
            const cost = costOf(r, () => {
                configure(r, Object.assign({}, moved, { PlaceLatitude: 48.25 }));
                tryVerify(() => r.view.flying, 5000, "the camera does not fly");
                tryVerify(() => !r.view.flying, 10000, "the camera is still flying");
            }, true);
            verify(cost.updates > 3, "updates of the flight: " + cost.updates);
            compare(cost.searches, 1, "one search in " + cost.updates + " updates");
        }

        // The clock runs across the pass at 60 simulated seconds a second. In the landscape Horizon view the
        // station is never in view, so the globe sets the pace.
        function test_issPassWithARunningClock() {
            const r = createIss({ View: "horizon" }, Date.UTC(2026, 11, 23, 4, 50));
            r.view.pixelWidth = 3840;
            r.view.pixelHeight = 2160;
            const scale = 60, start = Date.UTC(2026, 11, 23, 4, 50), until = Date.UTC(2026, 11, 23, 5, 0);
            const globe = Pacing.redrawIntervalMs({ motion: "fixed", speed: Pacing.DEFAULT_ORBIT_SPEED, zoom: Camera.VIEWS.horizon.zoom,
                pitch: Camera.VIEWS.horizon.pitch, pixelWidth: 3840, pixelHeight: 2160, maxFps: Pacing.DEFAULT_MAX_FPS,
                maxIntervalMs: Pacing.DEFAULT_MAX_INTERVAL_MS, timeScale: scale });
            const line = findChild(r.wallpaper, "infoLine");
            const updatesAt = [], searchesAt = [], intervals = [], whens = [];
            const instantOf = () => r.scheduler.updateCount + "@" + r.scheduler.timeMs;
            const onFrame = () => { updatesAt.push(instantOf()); intervals.push(r.scheduler.intervalMs); };
            const onSearch = () => searchesAt.push(instantOf());
            const onText = () => {
                const when = line.text.replace(/^.*ISS visible from Prague: (.*), up to .*$/, "$1");
                if (whens[whens.length - 1] !== when)
                    whens.push(when);
            };
            drainFrames(r.view.Window.window);
            settle(200);
            const searches = r.view.issPassSearchCount;
            r.scheduler.frameRequested.connect(onFrame);
            r.view.issPassSearchCountChanged.connect(onSearch);
            line.textChanged.connect(onText);
            onText();
            r.view.timeScale = scale;
            const rec = record(r, null, until, 20000);
            r.scheduler.frameRequested.disconnect(onFrame);
            r.view.issPassSearchCountChanged.disconnect(onSearch);
            line.textChanged.disconnect(onText);
            for (const interval of intervals.slice(2))
                verify(Math.abs(interval / globe - 1) < 1e-9, "the globe sets the pace: " + interval + ", " + globe);
            const minutes = 9, counts = perMinute(rec.updates, start, minutes + 1).slice(0, minutes);
            const total = counts.reduce((a, b) => a + b, 0), expected = minutes * Pacing.framesPerMinuteWithMinuteTicks(globe * scale);
            console.log("infoline-iss: updates per simulated minute " + counts.join(",") + " (computed " + expected / minutes + "), searches at "
                + searchesAt.join(" ") + "; " + whens.join(" | "));
            verify(inBand(total, expected), "updates " + total + ", computed " + expected);
            compare(searchesAt.length, 1, "one search for the next pass");
            compare(r.view.issPassSearchCount, searches + 1);
            verify(updatesAt.indexOf(searchesAt[0]) >= 0, "the search runs inside an update: " + searchesAt[0]);
            compare(whens.join(" | "), "in 4\u00a0min | in 3\u00a0min | in 2\u00a0min | in 1\u00a0min | now | Thu 04:08");
        }

        function test_issNoSearchWhilePaused() {
            const r = createIss({}, beforePass);
            r.view.pauseRequested = true;
            compareCost(costOf(r, () => {
                configure(r, { InfoLine: true, Iss: true, PlaceLatitude: 48.2, PlaceLongitude: 16.37 });
                r.view.issElementsOverride = otherElements;
                r.view.clockStart = afterPass;
            }, false), 0, 0, 0, "paused");
            const updates = r.scheduler.updateCount, searches = r.view.issPassSearchCount;
            r.view.pauseRequested = false;
            compare(r.scheduler.updateCount, updates + 1, "one update on resume");
            compare(r.view.issPassSearchCount, searches + 1, "with one search");
        }

        function test_issNoSearchWhenOff_data() {
            return [{ tag: "the ISS off", off: { Iss: false } }, { tag: "the info line off", off: { InfoLine: false } },
                { tag: "Mars", off: { Body: "mars" } }, { tag: "the Sun", off: { Body: "sun" } }];
        }

        function test_issNoSearchWhenOff(data) {
            const r = createIss({}, beforePass);
            const on = { InfoLine: true, Iss: true };
            configure(r, Object.assign({}, on, data.off));
            // Instants at which a search would be due.
            for (const clock of [afterPass, afterPass + 86400000, beforePass - 60000]) {
                setClock(r, clock, 0);
                compare(r.view.issPass, null, "no pass");
                compare(r.view.issPassSearchCount, 1, "no search");
            }
            tryVerify(() => r.view.ready, 30000);
            configure(r, on);
            tryVerify(() => r.view.issPass !== null && r.view.ready, 30000, "no pass after switching back on");
            drainFrames(r.view.Window.window);
            settle(200);
            compare(r.view.issPassSearchCount, 2, "one search after switching back on");
            compare(issText(r), "ISS visible from Prague: in 6\u00a0min, up to 66° high");
        }

        function test_issElementsTooOld() {
            const r = createIss({}, beforePass, oldElements);
            compare(r.view.issPass, null);
            compare(issText(r), "");
            compareCost(costOf(r, () => { r.view.clockStart = afterPass; }, true), 1, 1, 0, "elements too old");
        }

        // The ISS views: on the fallback orbit the line says so, on the live one it tells the pass.
        function test_issViews_data() {
            return [{ tag: "issChase" }, { tag: "issAbove" }];
        }

        function test_issViews(data) {
            const r = createIss({}, beforePass, oldElements);
            compare(issText(r), "", "nothing in Whole Earth");
            configure(r, { InfoLine: true, Iss: true, View: data.tag });
            tryVerify(() => r.view.shownIssView === data.tag, 5000);
            verify(!r.view.issLive);
            compare(issText(r), "ISS: not the live position");
            compare(r.view.issPassSearchCount, 0, "never a pass from the fallback orbit");
            r.view.issElementsOverride = elements;
            tryVerify(() => r.view.issLive, 5000);
            compare(issText(r), passText);
            compare(r.view.issPassSearchCount, 1);
            configure(r, { InfoLine: true, Iss: false, View: data.tag });
            tryVerify(() => r.view.issPass === null, 5000);
            compare(issText(r), "", "the live position without the ISS switch: neither text");
        }

        // --- The line's place ---------------------------------------------------------------

        // The wallpaper at w × h with the line on, its clock standing at `instant`.
        function createPlaced(w, h, entries) {
            const r = create(config(Object.assign({ InfoLine: true }, entries)));
            r.wallpaper.width = w;
            r.wallpaper.height = h;
            setClock(r, instant, 0);
            tryVerify(() => findChild(r.wallpaper, "infoLineText").text !== "", 5000, "the line has no text");
            return r;
        }

        // Where the line is: its left edge, its distance to the wallpaper's bottom and its width. The globe
        // fills the wallpaper, also under the panels.
        function comparePlace(r, left, bottom, width, what) {
            const label = findChild(r.wallpaper, "infoLineText");
            verify(label, "infoLineText not found");
            const topLeft = label.mapToItem(r.wallpaper, 0, 0);
            compare(JSON.stringify([topLeft.x, r.wallpaper.height - topLeft.y - label.height, label.width]),
                JSON.stringify([left, bottom, width]), what + ": left, distance to the bottom, width");
            const globe = r.view.mapToItem(r.wallpaper, 0, 0);
            compare(JSON.stringify([globe.x, globe.y, r.view.width, r.view.height]),
                JSON.stringify([0, 0, r.wallpaper.width, r.wallpaper.height]), what + ": the globe fills the wallpaper");
        }

        function test_placeInFreeArea_data() {
            return [
                { tag: "unset", left: 32, bottom: 28, width: 1216 },
                { tag: "empty", area: Qt.rect(0, 0, 0, 0), left: 32, bottom: 28, width: 1216 },
                { tag: "whole", area: Qt.rect(0, 0, 1280, 720), left: 32, bottom: 28, width: 1216 },
                { tag: "bottom panel", area: Qt.rect(0, 0, 1280, 658), left: 32, bottom: 90, width: 1216 },
                { tag: "left panel", area: Qt.rect(106, 0, 1174, 720), left: 138, bottom: 28, width: 1110 },
                { tag: "bottom and left", area: Qt.rect(106, 0, 1174, 658), left: 138, bottom: 90, width: 1110 },
                { tag: "right panel", area: Qt.rect(0, 0, 1200, 720), left: 32, bottom: 28, width: 1136 },
                { tag: "top panel", area: Qt.rect(0, 62, 1280, 658), left: 32, bottom: 28, width: 1216 },
                { tag: "larger than the wallpaper", area: Qt.rect(0, 0, 2560, 658), left: 32, bottom: 90, width: 1216 },
                { tag: "outside the wallpaper", area: Qt.rect(2000, 0, 500, 720), left: 32, bottom: 28, width: 1216 }
            ];
        }

        function test_placeInFreeArea(data) {
            const r = createPlaced(1280, 720);
            if (data.area !== undefined)
                r.wallpaper.freeArea = data.area;
            comparePlace(r, data.left, data.bottom, data.width, data.tag);
        }

        function test_placeFollowsFreeArea() {
            const r = createPlaced(1280, 720);
            const line = findChild(r.wallpaper, "infoLine");
            const bottomPanel = Qt.rect(0, 0, 1280, 658);
            r.wallpaper.freeArea = bottomPanel;
            comparePlace(r, 32, 90, 1216, "a bottom panel added");
            r.wallpaper.freeArea = Qt.rect(106, 0, 1174, 720);
            comparePlace(r, 138, 28, 1110, "moved to the left");
            r.wallpaper.freeArea = Qt.rect(106, 0, 1174, 658);
            comparePlace(r, 138, 90, 1110, "both");
            r.wallpaper.freeArea = Qt.rect(0, 0, 1280, 720);
            comparePlace(r, 32, 28, 1216, "both removed");
            r.wallpaper.freeArea = bottomPanel;
            compare(findChild(r.wallpaper, "infoLine"), line, "the same line has moved");
            configure(r, { InfoLine: false });
            tryCompare(r.loader, "item", null);
            configure(r, { InfoLine: true });
            tryVerify(() => r.loader.item !== null, 5000, "the line is not back");
            comparePlace(r, 32, 90, 1216, "switched on with a bottom panel");
            const again = findChild(r.wallpaper, "infoLine");
            r.wallpaper.width = 720;
            r.wallpaper.height = 1280;
            r.wallpaper.freeArea = Qt.rect(0, 0, 720, 1218);
            comparePlace(r, 32, 90, 656, "the screen turned");
            compare(findChild(r.wallpaper, "infoLine"), again, "the same line has moved");
            compare(findChild(r.wallpaper, "earthView"), r.view, "the same globe");
        }

        function test_placeWrapsInPortrait() {
            const r = createPlaced(720, 1280, { PlaceName: "Llanfairpwllgwyngyllgogerychwyrndrobwllllantysiliogogogoch, Anglesey" });
            r.wallpaper.freeArea = Qt.rect(106, 0, 614, 1218);
            comparePlace(r, 138, 90, 550, "a bottom and a left panel");
            const label = findChild(r.wallpaper, "infoLineText");
            verify(label.lineCount > 1, "the line wraps");
            verify(label.contentWidth <= label.width + 0.5, "no line wider than its place: " + label.contentWidth);
            verify(label.height >= label.contentHeight, "the whole text lies above the margin");
            const wrappedTop = label.mapToItem(r.wallpaper, 0, 0).y;
            verify(wrappedTop > 0, "inside the free area");
            configure(r, { InfoLine: true, PlaceName: "Brno" });
            tryCompare(label, "lineCount", 1);
            comparePlace(r, 138, 90, 550, "a short text");
            verify(label.mapToItem(r.wallpaper, 0, 0).y > wrappedTop, "the wrapped line grows upwards");
        }

        function test_placeMakesNoUpdate() {
            const r = createIss({}, beforePass);
            compare(r.view.issPassSearchCount, 1, "the search for the pass has been made");
            compareCost(costOf(r, () => r.wallpaper.freeArea = Qt.rect(0, 0, 192, 90), false, true), 0, 1, 0, "a changed area");
            comparePlace(r, 32, 46, 128, "after the change");
            compareCost(costOf(r, () => r.wallpaper.freeArea = Qt.rect(0, 0, 192, 90), false), 0, 0, 0, "the same area again");
            r.view.pauseRequested = true;
            verify(!r.scheduler.timerRunning, "no timer runs while paused");
            compareCost(costOf(r, () => r.wallpaper.freeArea = Qt.rect(20, 0, 172, 108), false, true), 0, 1, 0, "while paused");
            comparePlace(r, 52, 28, 108, "moved while paused");
            verify(!r.scheduler.timerRunning, "the timer stays stopped");
        }

        // --- Screenshots ----------------------------------------------------------------------

        function test_screenshots_data() {
            return [
                { tag: "landscape", w: 1280, h: 720, iss: false },
                { tag: "portrait", w: 720, h: 1280, iss: false },
                { tag: "iss-landscape", w: 1280, h: 720, iss: true },
                { tag: "iss-portrait", w: 720, h: 1280, iss: true }
            ];
        }

        function test_screenshots(data) {
            const window = Qt.createQmlObject("import QtQuick; Window { color: \"black\" }", root, "infoLineWindow");
            window.width = data.w;
            window.height = data.h;
            window.show();
            tryVerify(() => window.visibility !== Window.Hidden && window.contentItem.width === data.w && window.contentItem.height === data.h,
                5000, "the window has its size");
            const entries = { Clouds: "bundled", View: "closeUp" };
            const r = data.iss ? createIss(entries, beforePass, elements, window.contentItem)
                : create(config(Object.assign({ InfoLine: true }, entries)), window.contentItem);
            r.wallpaper.width = data.w;
            r.wallpaper.height = data.h;
            if (data.iss)
                compare(issText(r), passText);
            else
                setClock(r, instant, 0);
            tryVerify(() => r.view.ready, 30000, "the view did not become ready");
            const drainStart = Date.now();
            drainFrames(window);
            const drainedMs = Date.now() - drainStart;
            const label = findChild(r.wallpaper, "infoLineText");
            verify(label, "infoLineText not found");
            const topLeft = label.mapToItem(window.contentItem, 0, 0);
            compare(topLeft.x, 32, "32 px from the left");
            compare(window.height - (topLeft.y + label.height), 28, "28 px above the bottom");
            verify(topLeft.y > 0 && label.width === data.w - 64, "inside the window");
            verify(label.contentWidth <= label.width + 0.5, "no line wider than the window: " + label.contentWidth);
            console.log("infoline: " + data.tag + " " + label.lineCount + " line(s), " + label.contentWidth.toFixed(0)
                + " px wide, text height " + label.height);
            // grabToImage asks for a frame and draws the item once more inside it, which can take longer
            // than any fixed wait on a loaded host: the time for the file starts with that frame's swap.
            let saved = false;
            const grabStart = Date.now();
            drainFrames(window, () => {
                verify(window.contentItem.grabToImage((result) => {
                    saved = result.saveToFile(localPath("../../build/screenshots/wallpaper-infoline-" + data.tag + ".png"));
                }, Qt.size(data.w, data.h)));
            });
            console.log("infoline: " + data.tag + " drained in " + drainedMs + " ms, the screenshot's frame swapped after "
                + (Date.now() - grabStart) + " ms");
            tryVerify(() => saved, 10000, "the screenshot was not saved");
            // Narrower than the line (a portrait screen with a long place name): the line wraps
            // upwards, stays inside the window and keeps its margins.
            const oneLine = label.lineCount;
            const narrow = Math.floor(label.contentWidth * 0.6) + 64;
            window.width = narrow;
            r.wallpaper.width = narrow;
            tryVerify(() => label.lineCount > oneLine, 2000, "the line wraps when the screen is narrower than the line");
            const wrapped = label.mapToItem(window.contentItem, 0, 0);
            compare(wrapped.x, 32);
            compare(window.height - (wrapped.y + label.height), 28, "the wrapped line grows upwards");
            verify(wrapped.y > 0 && label.contentWidth <= label.width + 0.5, "the wrapped line stays inside the window");
            console.log("infoline: " + data.tag + " at " + narrow + " px wide: " + label.lineCount + " lines");
            window.hide();
            window.destroy();
            wait(200); // the test window is gone before the next test counts frames
        }

        // No view of this test made an aurora request or one for the ISS's orbit.
        function cleanupTestCase() {
            compare(JSON.stringify(Aurora.sharedAgent.requestLog), "[]", "aurora requests were made");
            compare(JSON.stringify(OrbitAgent.sharedAgent.requestLog), "[]", "requests for the ISS's orbit were made");
        }
    }
}
