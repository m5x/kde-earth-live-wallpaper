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
// - screenshots of the wallpaper with the line (landscape and portrait) in build/screenshots/.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/pacing.mjs" as Pacing
import "../../build/package/contents/ui/aurora.mjs" as Aurora
import "../../build/package/contents/ui/issorbit.mjs" as OrbitAgent

Item {
    id: root

    width: 192
    height: 108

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
                { width: parent.width, height: parent.height, configuration: configuration });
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

        // --- Screenshots ----------------------------------------------------------------------

        function test_screenshots_data() {
            return [
                { tag: "landscape", w: 1280, h: 720 },
                { tag: "portrait", w: 720, h: 1280 }
            ];
        }

        function test_screenshots(data) {
            const window = Qt.createQmlObject("import QtQuick; Window { color: \"black\" }", root, "infoLineWindow");
            window.width = data.w;
            window.height = data.h;
            window.show();
            tryVerify(() => window.visibility !== Window.Hidden, 5000);
            const r = create(config({ InfoLine: true, Clouds: "bundled", View: "closeUp" }), window.contentItem);
            r.wallpaper.width = data.w;
            r.wallpaper.height = data.h;
            setClock(r, instant, 0);
            tryVerify(() => r.view.ready, 30000, "the view did not become ready");
            wait(200);
            const label = findChild(r.wallpaper, "infoLineText");
            verify(label, "infoLineText not found");
            const topLeft = label.mapToItem(window.contentItem, 0, 0);
            compare(topLeft.x, 32, "32 px from the left");
            compare(window.height - (topLeft.y + label.height), 28, "28 px above the bottom");
            verify(topLeft.y > 0 && label.width === data.w - 64, "inside the window");
            verify(label.contentWidth <= label.width + 0.5, "no line wider than the window: " + label.contentWidth);
            console.log("infoline: " + data.tag + " " + label.lineCount + " line(s), " + label.contentWidth.toFixed(0)
                + " px wide, text height " + label.height);
            let saved = false;
            verify(window.contentItem.grabToImage((result) => {
                saved = result.saveToFile(localPath("../../build/screenshots/wallpaper-infoline-" + data.tag + ".png"));
            }, Qt.size(data.w, data.h)));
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
