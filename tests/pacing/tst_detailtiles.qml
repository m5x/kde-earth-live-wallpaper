// SPDX-License-Identifier: MIT
// Headless pacing tests of the detail window's tiles in the assembled EarthView (build/package) under Mesa
// llvmpipe on Xvfb: when a view requests the files of a window, in which order it releases and loads them and what
// that costs in scheduler updates and frames (docs/pacing.md "The detail window"). The folders are generated
// (tests/render/detail-fixtures.mjs, in build/pacing/fixtures/detail/):
// - switching the tiles on costs two updates and at most two frames: the one asked for and the one that shows the
//   window;
// - replacing a window: the update that notices the move releases the tiles that leave, a frame
//   synchronised after it is swapped, only then the new files are requested, and one more update shows them; the same
//   for a jump, a change of rows, another folder, tiles switched off and on, and a close view left and entered
//   again before a frame was drawn;
// - nothing is drawn while paused, whatever arrives or changes; the resume's single update shows the window;
// - a camera flight loads only the window it ends on;
// - an orbit shows tiles up to 1 °/s, one revolution loads 24 files for 6 windows;
// - a missing, an incomplete and a damaged folder are not asked again until an input changes; a folder removed
//   while in use (by the loopback server tests/clouds/server.mjs, its address in build/pacing/server.mjs)
//   leaves the window shown and lets the next one fall back;
// - a folder whose path has "#", "?", "%", a space or a letter like "ž" (fixtures/detail-paths/) shows its window at
//   the same cost, and an incomplete or a missing one there falls back like any other;
// - two views hold their own windows;
// - the update that enters another body, the Sun, the Earth & Moon view or an ISS view releases the tiles;
// - the station's model comes with the update that enters an ISS view, or, when that update releases tiles, with one more
//   update after a frame synchronised after the release has been swapped.
// The clock stands still. An orbit is moved by setting the clock, which moves the camera without a flight and
// costs one update. The small views choose their window like a 4K screen (pixelWidth, pixelHeight). The
// night sky, the clouds and the eclipses are off. Every window of counted updates and frames starts after
// drainFrames.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/issorbit.mjs" as OrbitAgent
import "../../build/pacing/server.mjs" as Server
import "../node/fixtures/iss-reference.mjs" as Reference

Item {
    id: root

    width: 384
    height: 108

    TestCase {
        id: testCase

        name: "DetailTilesPacing"
        when: windowShown

        readonly property real t0: Date.UTC(2026, 2, 20, 12, 0, 0)
        readonly property vector4d none: Qt.vector4d(0, 0, 0, 0)
        readonly property var imageNames: ["detailDay0", "detailDay1", "detailDay2", "detailDay3", "detailNight0", "detailNight1", "detailNight2", "detailNight3"]

        // Frames swapped and, while log is an array, the order of events: "U" an update (with the window it left
        // drawn), "sync" and "swap" a frame of the window, "+" and "-" a tile's file requested and released.
        // The QML connections are made before the view's own, so they are delivered in the order of the events.
        property int frames: 0
        property var log: null

        Connections {
            id: windowWatch
            target: null
            function onAfterSynchronizing() {
                testCase.note({ kind: "sync" });
            }
            function onFrameSwapped() {
                testCase.frames += 1;
                testCase.note({ kind: "swap" });
            }
        }

        function note(event) {
            if (log !== null)
                log.push(event);
        }

        function init() {
            failOnWarning(/./);
            windowWatch.target = root.Window.window;
            log = null;
        }

        // --- Helpers ------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/pacing/fixtures/" + name).toString();
        }

        function folder(name) {
            return fixture("detail/" + name + "/");
        }

        // A Horizon view over 20° N 13° E, which looks at the window of the columns 2 and 3 and the rows 0 and 1, in an
        // orbit of 0.4 °/s whose clock stands still: { view, scheduler, layer, images }. Tiles only with props.
        function create(props) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const view = createTemporaryObject(component, root, Object.assign({ width: 192, height: 108, pixelWidth: 3840, pixelHeight: 2160,
                view: "horizon", lat: 20, lon: 13, motion: "orbit", orbitSpeed: 0.4, timeScale: 0, clockStart: t0, cloudMode: "off", nightSky: false,
                solarEclipse: false, lunarEclipse: false, dayMap: fixture("grey.png"), nightMap: fixture("night-black.png"),
                normalSpecularMap: fixture("flat.png") }, props));
            verify(view, "EarthView could not be instantiated");
            const r = { view: view, scheduler: findChild(view, "redrawScheduler"), layer: findChild(view, "detailTiles"), images: {} };
            for (const name of imageNames) {
                r.images[name] = findChild(view, name);
                verify(r.images[name], name + " not found");
            }
            tryVerify(() => view.ready, 30000, "the view did not become ready");
            drainFrames();
            return r;
        }

        // The same with a window of the folder shown.
        function createShown(name, props) {
            const r = create(Object.assign({ detailTiles: true, detailTileBase: folder(name) }, props));
            waitWindow(r);
            return r;
        }

        // Waits until a complete window is drawn and its frame has been swapped.
        function waitWindow(r) {
            tryVerify(() => r.view.detailShown, 30000, "the window is not shown");
            drainFrames();
        }

        // Requests one frame and waits until a frame synchronised after the request has been swapped: every frame
        // requested before is then delivered.
        function drainFrames() {
            const window = root.Window.window;
            let synced = false, swapped = false;
            const onSync = () => { synced = true; };
            const onSwap = () => { if (synced) swapped = true; };
            window.afterSynchronizing.connect(onSync);
            window.frameSwapped.connect(onSwap);
            window.update();
            tryVerify(() => swapped, 30000, "the requested frame was not swapped");
            window.afterSynchronizing.disconnect(onSync);
            window.frameSwapped.disconnect(onSwap);
        }

        // The updates and the frames that change() and what follows it cost: until until() holds, then no frame for
        // 300 ms and a drain, whose own frame is not counted.
        function cost(r, change, until) {
            drainFrames();
            const updates = r.scheduler.updateCount, before = frames;
            change();
            tryVerify(until, 30000, "the change did not take effect");
            for (let seen = -1; seen !== frames;) {
                seen = frames;
                wait(300);
            }
            drainFrames();
            return { updates: r.scheduler.updateCount - updates, frames: frames - before - 1 };
        }

        // No update and no frame for a while.
        function verifyQuiet(r, message) {
            drainFrames();
            const updates = r.scheduler.updateCount, before = frames;
            wait(600);
            compare(r.scheduler.updateCount - updates, 0, message + ": updates");
            compare(frames - before, 0, message + ": frames");
        }

        // The tiles drawn now: a copy, because a stored value-type property follows the property.
        function drawn(r) {
            const w = r.view.detailWindow;
            return Qt.vector4d(w.x, w.y, w.z, w.w);
        }

        // The files held by the tiles' Images, as "day-2-0" and so on.
        function held(r) {
            return imageNames.map(n => r.images[n].source.toString()).filter(s => s !== "").map(s => s.replace(/^.*\/(.*)\.ktx$/, "$1")).sort();
        }

        // The eight files of the window with its north-west tile at col, row.
        function filesOf(col, row) {
            const names = [];
            for (const map of ["day", "night"])
                for (const c of [col, (col + 1) % 6])
                    for (const y of [row, row + 1])
                        names.push(map + "-" + c + "-" + y);
            return names.sort();
        }

        // Moves the orbit by degrees of longitude from where the view was created, in one update.
        function orbitTo(r, degrees) {
            r.view.clockStart = t0 + degrees / 0.4 * 1000;
        }

        // Records the view's events from now on.
        function record(r) {
            const events = [];
            for (const name of imageNames) {
                const image = r.images[name];
                image.sourceChanged.connect(() => note({ kind: image.source.toString() !== "" ? "+" : "-", name: name, held: held(r).length }));
            }
            r.scheduler.updateCountChanged.connect(() => note({ kind: "U", window: drawn(r), shown: r.view.detailShown }));
            log = events;
            return events;
        }

        // The order of a replacement: the update that releases drawn tiles, then a frame synchronised and swapped after
        // the last release, then the first request, with never more than eight files held. Returns the first update's
        // event after the first release.
        function verifyOrder(events, tag) {
            console.log(tag + ": " + events.map(e => e.kind === "U" ? "U(" + (e.shown ? "shown" : e.window.w ? "shared" : "none") + ")" : e.kind).join(" ")
                .replace(/((?:- ?)+)/g, "- ").replace(/((?:\+ ?)+)/g, "+ "));
            const firstRequest = events.findIndex(e => e.kind === "+");
            const lastRelease = events.map((e, i) => e.kind === "-" && i < firstRequest ? i : -1).reduce((a, b) => Math.max(a, b), -1);
            verify(lastRelease >= 0, tag + ": tiles were released before any was requested");
            verify(!events.some((e, i) => e.kind === "-" && i > firstRequest), tag + ": nothing is released after the first request");
            const sync = events.findIndex((e, i) => i > lastRelease && e.kind === "sync");
            const swap = events.findIndex((e, i) => i > sync && e.kind === "swap");
            verify(sync > lastRelease && swap > sync && swap < firstRequest, tag + ": a frame was synchronised and swapped before the first request");
            verify(events.every(e => e.held === undefined || e.held <= 8), tag + ": more than eight files held");
            return events.slice(events.findIndex(e => e.kind === "-")).find(e => e.kind === "U");
        }

        function compareCost(actual, updates, framesExpected, message) {
            console.log(message + ": " + actual.updates + " updates, " + actual.frames + " frames");
            compare(actual.updates, updates, message + ": updates");
            compare(actual.frames, framesExpected, message + ": frames");
        }

        // A window that follows no release: the update asked for and the one that shows the window. They share a frame
        // when the tiles have loaded before the first one's is drawn.
        function compareFirst(actual, message) {
            console.log(message + ": " + actual.updates + " updates, " + actual.frames + " frames");
            compare(actual.updates, 2, message + ": updates");
            verify(actual.frames === 2 || actual.frames === 1, message + ": " + actual.frames + " frames");
        }

        // --- The first window -----------------------------------------------------------

        function test_firstWindow() {
            const r = create({});
            compare(r.layer.filesRequested, 0);
            compare(findChild(r.view, "detailTileNone").status, Image.Null);
            const c = cost(r, () => {
                r.view.detailTileBase = folder("grey");
                r.view.detailTiles = true;
            }, () => r.view.detailShown);
            compareFirst(c, "switched on");
            compare(r.view.detailWindow, Qt.vector4d(2, 2, 0, 1));
            compare(r.layer.filesRequested, 8);
            compare(held(r), filesOf(2, 0));
            verifyQuiet(r, "with the window shown");

            // Off: the update that is asked for releases the tiles.
            const off = cost(r, () => { r.view.detailTiles = false; }, () => !r.view.detailShown);
            compareCost(off, 1, 1, "switched off");
            compare(held(r), []);
            compare(r.view.detailWindow, none);
            // On again without a folder: nothing is requested and nothing is wrong.
            r.view.detailTileBase = "";
            r.view.detailTiles = true;
            wait(300);
            compare(r.layer.filesRequested, 8);
            verify(!r.layer.failed);
        }

        // --- Replacing a window -----------------------------------------------------------

        // change: what makes the window move, in one update; shared: the window that update leaves drawn; files: requested.
        function test_replacement_data() {
            return [
                { tag: "column-east", change: r => orbitTo(r, 60), win: [3, 0], shared: Qt.vector4d(3, 1, 0, 1), files: 4 },
                { tag: "column-west", change: r => orbitTo(r, -60), win: [1, 0], shared: Qt.vector4d(2, 1, 0, 1), files: 4 },
                { tag: "column-over-180", lon: 133, change: r => orbitTo(r, 60), from: [4, 0], win: [5, 0], shared: Qt.vector4d(5, 1, 0, 1), files: 4 },
                { tag: "jump", change: r => orbitTo(r, 180), win: [5, 0], shared: none, files: 8 },
                // Another place while paused: the resume's update shows it without a flight.
                { tag: "rows", before: r => { r.view.pauseRequested = true; r.view.lat = -45; wait(100); }, change: r => { r.view.pauseRequested = false; }, win: [2, 1], shared: none, files: 8 },
                { tag: "folder", change: r => { r.view.detailTileBase = folder("colours"); }, win: [2, 0], shared: none, files: 8 }
            ];
        }

        function test_replacement(data) {
            const r = createShown("grey", data.lon !== undefined ? { lon: data.lon } : {}), from = data.from || [2, 0];
            compare(held(r), filesOf(...from));
            if (data.before)
                data.before(r);
            const events = record(r), requested = r.layer.filesRequested, shown = r.layer.windowsShown;
            const c = cost(r, () => data.change(r), () => r.layer.windowsShown === shown + 1);
            log = null;
            const noticed = verifyOrder(events, data.tag);
            compare(noticed.window, data.shared, "drawn from the update that notices the move");
            verify(!noticed.shown);
            compareCost(c, 2, 2, data.tag);
            compare(r.view.detailWindow, Qt.vector4d(data.win[0], 2, data.win[1], 1));
            verify(r.view.detailShown);
            compare(r.layer.filesRequested - requested, data.files);
            compare(held(r), filesOf(...data.win));
            verifyQuiet(r, "afterwards");
        }

        // The tiles go and are wanted again before a frame is drawn: the request still waits for one.
        function test_wantedAgainAtOnce_data() {
            return [
                { tag: "switched-off-and-on", leave: r => { r.view.detailTiles = false; }, enter: r => { r.view.detailTiles = true; } },
                { tag: "zoomed-out-and-in", leave: r => { r.view.zoom = 1; }, enter: r => { r.view.zoom = 4.2; } }
            ];
        }

        function test_wantedAgainAtOnce(data) {
            const r = createShown("grey", {}), events = record(r), shown = r.layer.windowsShown;
            data.leave(r);
            r.scheduler.update();
            compare(held(r), [], "released by the update");
            compare(r.view.detailWindow, none);
            data.enter(r);
            r.scheduler.update();
            compare(held(r), [], "no request before the release's frame");
            tryVerify(() => r.layer.windowsShown === shown + 1, 30000, "the window is shown again");
            log = null;
            verifyOrder(events, data.tag);
            compare(r.view.detailWindow, Qt.vector4d(2, 2, 0, 1));
        }

        // A second move while the tiles of the first load: they are dropped, the column shown by both stays.
        function test_movedWhileLoading() {
            const r = createShown("grey", {}), shown = r.layer.windowsShown;
            // At the moment the files of the window to the east are requested, the view moves back.
            const back = () => {
                r.layer.filesRequestedChanged.disconnect(back);
                Qt.callLater(() => orbitTo(r, 0));
            };
            r.layer.filesRequestedChanged.connect(back);
            const events = record(r);
            orbitTo(r, 60);
            tryVerify(() => r.layer.windowsShown === shown + 1, 30000, "a window is shown");
            log = null;
            compare(r.view.detailWindow, Qt.vector4d(2, 2, 0, 1));
            compare(held(r), filesOf(2, 0));
            verify(events.every(e => e.kind !== "U" || e.shown || e.window.x === 3 && e.window.y === 1), "the shared column stays drawn");
            verify(events.every(e => e.held === undefined || e.held <= 8));
        }

        // --- Pause --------------------------------------------------------------------------

        // The frames of an update after which the view was paused: the update's, and at most the one that Qt draws
        // whenever a pause stops the scheduler's timer.
        function verifyPauseFrames(count) {
            verify(count === 1 || count === 2, count + " frames of the update before the pause");
        }

        // Tiles that arrive in a paused view whose frames have all been drawn: not one frame. The layer is told here
        // what the resume's update will tell it, because no update runs while the view is paused.
        function test_arrivalWhilePaused() {
            const r = create({});
            r.view.pauseRequested = true;
            r.view.detailTileBase = folder("grey");
            r.view.detailTiles = true;
            wait(100);
            drainFrames();
            const updates = r.scheduler.updateCount, before = frames;
            r.layer.commit(r.scheduler.targetCamera, r.view.pixelWidth, r.view.pixelHeight, folder("grey"));
            tryVerify(() => r.layer.loaded, 30000, "the tiles load while paused");
            wait(600);
            compare(frames - before, 0, "frames");
            compare(r.scheduler.updateCount - updates, 0, "updates");
            compare(r.view.detailWindow, none);
            const c = cost(r, () => { r.view.pauseRequested = false; }, () => r.view.detailShown);
            compareCost(c, 1, 1, "the resume");
            compare(r.layer.filesRequested, 8);
        }

        function test_pausedDuringTheLoad() {
            const r = create({});
            drainFrames();
            const updates = r.scheduler.updateCount, before = frames;
            const pause = () => { r.view.pauseRequested = true; };
            r.layer.filesRequestedChanged.connect(pause);
            r.view.detailTileBase = folder("grey");
            r.view.detailTiles = true;
            tryVerify(() => r.layer.loaded, 30000, "the tiles load while paused");
            r.layer.filesRequestedChanged.disconnect(pause);
            for (const name of imageNames)
                compare(r.images[name].status, Image.Ready, name);
            wait(600);
            compare(r.scheduler.updateCount - updates, 1, "only the update that asked for the window");
            verifyPauseFrames(frames - before);
            verify(!r.view.detailShown);
            compare(r.view.detailWindow, none);

            // A change of an input while paused draws nothing either.
            drainFrames();
            const drained = frames;
            r.view.detailTiles = false;
            r.view.detailTileBase = folder("colours");
            wait(300);
            r.view.detailTileBase = folder("grey");
            r.view.detailTiles = true;
            wait(600);
            compare(r.scheduler.updateCount - updates, 1);
            compare(frames - drained, 0);

            const c = cost(r, () => { r.view.pauseRequested = false; }, () => r.view.detailShown);
            compareCost(c, 1, 1, "the resume");
            compare(r.layer.filesRequested, 8, "nothing was loaded again");
        }

        // Paused in the update that releases tiles: its frame is still drawn, then the next tiles load, and the
        // resume shows them. With a tile that cannot be read, the shared column stays drawn until the resume.
        function test_pausedAfterTheRelease_data() {
            return [{ tag: "loads", folder: "grey" }, { tag: "fails", folder: "damaged" }];
        }

        function test_pausedAfterTheRelease(data) {
            const fails = data.folder === "damaged", r = createShown(data.folder, {});
            drainFrames();
            const updates = r.scheduler.updateCount, before = frames;
            const pause = () => { r.view.pauseRequested = true; };
            r.scheduler.updateCountChanged.connect(pause);
            if (fails)
                expectDamage();
            orbitTo(r, 60);
            tryVerify(() => fails ? r.layer.failed : r.layer.loaded, 30000, "the next tiles");
            r.scheduler.updateCountChanged.disconnect(pause);
            wait(600);
            compare(r.scheduler.updateCount - updates, 1);
            verifyPauseFrames(frames - before);
            compare(r.view.detailWindow, Qt.vector4d(3, 1, 0, 1), "the shared column stays");
            const c = cost(r, () => { r.view.pauseRequested = false; }, () => fails ? r.view.detailWindow.w === 0 : r.view.detailShown);
            compareCost(c, 1, 1, "the resume");
            compare(held(r), fails ? [] : filesOf(3, 0));
        }

        // The next tiles cannot be read, and an input changes before an update can release the shared column: the
        // resume's update releases it and tries the whole window again.
        function test_retryWhileTheSharedColumnIsDrawn() {
            const r = createShown("damaged", {});
            expectDamage();
            const pause = () => { r.view.pauseRequested = true; };
            r.scheduler.updateCountChanged.connect(pause);
            orbitTo(r, 60);
            tryVerify(() => r.layer.failed, 30000, "the next tiles");
            r.scheduler.updateCountChanged.disconnect(pause);
            r.view.detailTiles = false;
            r.view.detailTiles = true;
            wait(300);
            compare(r.view.detailWindow, Qt.vector4d(3, 1, 0, 1), "the shared column stays while paused");
            compare(r.layer.filesRequested, 12);
            expectDamage();
            r.view.pauseRequested = false;
            compare(r.view.detailWindow, none, "released by the resume's update");
            tryVerify(() => r.layer.failed, 30000, "tried again");
            compare(r.layer.filesRequested, 20);
            compare(held(r), []);
        }

        // --- Flights --------------------------------------------------------------------------

        function test_flight() {
            const r = createShown("grey", { motion: "fixed" }), requested = r.layer.filesRequested, shown = r.layer.windowsShown;
            // To a place whose window has no tile of the first.
            r.view.lat = -25;
            r.view.lon = 134;
            tryVerify(() => r.view.flying, 5000);
            tryVerify(() => !r.view.flying && r.view.detailShown, 30000, "the flight ends on its window");
            drainFrames();
            compare(r.layer.filesRequested - requested, 8, "files of one window");
            compare(r.layer.windowsShown - shown, 1);
            const end = drawn(r);
            verify(end.x === 4 && end.w === 1, "over Australia: " + end);
            // A move inside the window loads nothing.
            r.view.lat = -27;
            tryVerify(() => r.view.flying, 5000);
            tryVerify(() => !r.view.flying, 30000);
            compare(r.layer.filesRequested - requested, 8);
            compare(r.view.detailWindow, end);
            // To Whole Earth: the flight's first update releases the tiles.
            const events = record(r);
            r.view.view = "wholeEarth";
            tryVerify(() => r.view.flying, 5000);
            tryVerify(() => !r.view.flying, 30000);
            log = null;
            const first = events.findIndex(e => e.kind === "U");
            compare(events[first].window, none, "nothing drawn from the first update on");
            compare(events.slice(0, first).filter(e => e.kind === "-").length, 8, "released by the first update");
            compare(held(r), []);
            compare(r.layer.filesRequested - requested, 8);
        }

        // --- The orbit ------------------------------------------------------------------------

        // One revolution in steps of 10°, each shown before the next.
        function test_orbitRevolution() {
            const r = createShown("grey", {}), requested = r.layer.filesRequested, shown = r.layer.windowsShown;
            for (let degrees = 10; degrees <= 360; degrees += 10) {
                const updates = r.scheduler.updateCount;
                orbitTo(r, degrees);
                tryVerify(() => r.scheduler.updateCount > updates && r.view.detailShown, 30000, "a window at " + degrees + "°");
            }
            compare(r.layer.windowsShown - shown, 6, "windows of a revolution");
            compare(r.layer.filesRequested - requested, 24, "12 tile positions by day and by night");
            compare(r.view.detailWindow, Qt.vector4d(2, 2, 0, 1));
        }

        function test_orbitLimit_data() {
            return [
                { tag: "1", motion: "orbit", speed: 1, shown: true },
                { tag: "-1", motion: "orbit", speed: -1, shown: true },
                { tag: "1.01", motion: "orbit", speed: 1.01, shown: false },
                { tag: "-1.01", motion: "orbit", speed: -1.01, shown: false },
                { tag: "sun-3", motion: "sun", speed: 3, shown: true },
                { tag: "fixed-3", motion: "fixed", speed: 3, shown: true }
            ];
        }

        function test_orbitLimit(data) {
            const props = { motion: data.motion, orbitSpeed: data.speed, detailTiles: true, detailTileBase: folder("grey") };
            const r = create(props);
            if (data.shown) {
                waitWindow(r);
                compare(r.layer.filesRequested, 8);
            } else {
                wait(300);
                compare(r.layer.filesRequested, 0);
                verify(!r.view.detailShown);
            }
        }

        function test_orbitSpeedChange() {
            const r = createShown("grey", {});
            const up = cost(r, () => { r.view.orbitSpeed = 3; }, () => r.view.detailWindow.w === 0);
            compareCost(up, 1, 1, "raised to 3 °/s");
            compare(held(r), []);
            const down = cost(r, () => { r.view.orbitSpeed = 0.4; }, () => r.view.detailShown);
            compareFirst(down, "lowered to 0.4 °/s");
        }

        // --- Folders that cannot be used --------------------------------------------------------

        // Our warning, and Qt's two about the file. Each call takes one message; any further one fails.
        function expectDamage() {
            ignoreWarning(/DetailTiles: the tile .*day-4-0\.ktx cannot be read; the 8K maps are shown instead/);
            ignoreWarning(/Invalid values in header of KTX file day-4-0\.ktx/);
            ignoreWarning(/QML Image: Error decoding: .*day-4-0\.ktx/);
        }

        function expectWarnings(name) {
            if (name === "damaged")
                expectDamage();
            else if (name !== "nowhere")
                ignoreWarning(name === "incomplete" ? /DetailTiles: only 35 of the 36 tiles are in .*incomplete\/; the 8K maps are shown instead/
                    : /DetailTiles: the tiles in .*sizes\/ are not all of one size; the 8K maps are shown instead/);
        }

        // The view looks at the window of the columns 3 and 4, which has the tile that is damaged or of another size.
        function test_unusableFolder_data() {
            return [{ tag: "nowhere", files: 0 }, { tag: "incomplete", files: 0 }, { tag: "damaged", files: 8 }, { tag: "sizes", files: 8 }];
        }

        function test_unusableFolder(data) {
            const r = create({ lon: 73 });
            expectWarnings(data.tag);
            const c = cost(r, () => {
                r.view.detailTileBase = folder(data.tag);
                r.view.detailTiles = true;
            }, () => r.layer.failed);
            compareCost(c, 1, 1, "a folder that cannot be used costs the update asked for");
            compare(r.layer.filesRequested, data.files);
            compare(held(r), []);
            compare(r.view.detailWindow, none);

            // Other windows: no further look, request or warning.
            for (const degrees of [60, 120, 0]) {
                const moved = cost(r, () => orbitTo(r, degrees), () => r.scheduler.timeMs === r.view.clockStart);
                compareCost(moved, 1, 1, "moved by " + degrees + "°");
            }
            compare(r.layer.filesRequested, data.files);

            // Switched off and on: tried again.
            expectWarnings(data.tag);
            r.view.detailTiles = false;
            tryVerify(() => !r.layer.failed, 5000);
            r.view.detailTiles = true;
            tryVerify(() => r.layer.failed, 30000, "tried again");
            compare(r.layer.filesRequested, 2 * data.files);
            // Another folder: tried, and shown.
            r.view.detailTileBase = folder("grey");
            waitWindow(r);
            compare(r.view.detailWindow, Qt.vector4d(3, 2, 0, 1));
        }

        // Folders below directories whose names have characters that mean something in a URL (tools/pacing-test.sh says
        // what each name is for): "grey" is complete, "incomplete" lacks a file, "nowhere" does not exist.
        function test_folderPath_data() {
            const names = ["plain", "hash#x", "query?x", "esc%41x", "per%cent", "enc%23x", "100% x", "a b", "žluť", "all #?% ž", "taken#x"];
            const at = name => fixture("detail-paths/") + encodeURIComponent(name) + "/";
            // With four slashes Qt parses the path only once.
            return names.map(name => ({ tag: name, base: at(name) }))
                .concat({ tag: "four slashes", base: at("hash#x").replace("file:///", "file:////") });
        }

        function test_folderPath(data) {
            const r = create({});
            const first = cost(r, () => {
                r.view.detailTileBase = data.base + "grey/";
                r.view.detailTiles = true;
            }, () => r.view.detailShown);
            compareFirst(first, data.tag);
            compare(r.layer.filesRequested, 8);
            orbitTo(r, 60);
            tryVerify(() => r.view.detailShown && r.view.detailWindow.x === 3, 30000, "the next window");
            compare(r.layer.filesRequested, 12);

            // One warning, with the number of files. It prints the address as QML writes a URL: a space and a letter
            // like "ž" as they are.
            const address = Qt.resolvedUrl(data.base + "incomplete/").toString().replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
            ignoreWarning(new RegExp("DetailTiles: only 35 of the 36 tiles are in " + address + "; the 8K maps are shown instead"));
            r.view.detailTileBase = data.base + "incomplete/";
            tryVerify(() => r.layer.failed, 30000, "the incomplete folder is refused");
            compare(r.view.detailWindow, none);
            wait(300);

            // No message for the missing one.
            const updates = r.scheduler.updateCount;
            r.view.detailTileBase = data.base + "nowhere/";
            tryVerify(() => r.scheduler.updateCount > updates && r.layer.failed, 30000, "the missing folder is refused");
            wait(300);
            compare(r.layer.filesRequested, 12);

            r.view.detailTileBase = data.base + "grey/";
            waitWindow(r);
            compare(r.layer.filesRequested, 20);
        }

        // The next window has the damaged tile: the shared column goes with one update of its own.
        function test_damagedNextWindow() {
            const r = createShown("damaged", {}), events = record(r);
            expectDamage();
            const c = cost(r, () => orbitTo(r, 60), () => r.layer.failed && r.view.detailWindow.w === 0);
            log = null;
            compareCost(c, 2, 2, "the move and the release of the shared column");
            compare(events.filter(e => e.kind === "U").map(e => e.window.y), [1, 0]);
            compare(held(r), []);
            verifyQuiet(r, "after the failure");
        }

        // The folder goes while its window is shown.
        function test_folderRemoved() {
            const r = create({ detailTiles: true, detailTileBase: fixture("aurora/detail-removed/") });
            waitWindow(r);
            const xhr = new XMLHttpRequest();
            xhr.open("POST", Server.BASE + "/_remove/detail-removed");
            xhr.send();
            tryVerify(() => xhr.readyState === XMLHttpRequest.DONE, 5000);
            compare(xhr.status, 200, xhr.responseText);
            verifyQuiet(r, "the folder is gone");
            verify(r.view.detailShown, "the window stays");
            compare(cost(r, () => r.view.boost(0), () => true).updates, 1);
            compare(r.view.detailWindow, Qt.vector4d(2, 2, 0, 1), "also after another update");
            const c = cost(r, () => orbitTo(r, 60), () => r.layer.failed && r.view.detailWindow.w === 0);
            compareCost(c, 2, 2, "the next window falls back");
            compare(r.layer.filesRequested, 8);
            compare(held(r), []);
        }

        // --- Two views ------------------------------------------------------------------------

        function test_twoViews() {
            const a = createShown("grey", {}), b = create({ x: 192, lon: 133 });
            const updates = a.scheduler.updateCount;
            const first = cost(b, () => {
                b.view.detailTileBase = folder("grey");
                b.view.detailTiles = true;
            }, () => b.view.detailShown);
            compareFirst(first, "the second view's window");
            compare(a.scheduler.updateCount, updates, "no update of the first view");
            compare([a.layer.filesRequested, b.layer.filesRequested], [8, 8]);
            compare(a.view.detailWindow, Qt.vector4d(2, 2, 0, 1));
            compare(b.view.detailWindow, Qt.vector4d(4, 2, 0, 1));
            // One paused: the other still replaces its window.
            a.view.pauseRequested = true;
            const second = cost(b, () => orbitTo(b, 60), () => b.view.detailWindow.x === 5 && b.view.detailShown);
            compareCost(second, 2, 2, "the second view's next window");
            compare(a.scheduler.updateCount, updates);
            compare(a.view.detailWindow, Qt.vector4d(2, 2, 0, 1));
            compare(held(a), filesOf(2, 0));
            compare(held(b), filesOf(5, 0));
        }

        // --- Another body and other views -----------------------------------------------------------

        // The update that leaves the Earth's close view releases the tiles; back in it they are loaded again.
        function test_leftAndBack_data() {
            return [
                { tag: "mars", input: "body", value: "mars", back: "earth" },
                { tag: "sun", input: "body", value: "sun", back: "earth" },
                { tag: "earth-moon", input: "view", value: "earthMoon", back: "horizon" },
                { tag: "iss-chase", input: "view", value: "issChase", back: "horizon" },
                { tag: "iss-above", input: "view", value: "issAbove", back: "horizon" }
            ];
        }

        function test_leftAndBack(data) {
            const elements = Reference.ELEMENT_SETS.find(s => s.source === "celestrak-1.raw").elements;
            const r = createShown("grey", { bodyMapBase: fixture("set-0/planets/"), clockStart: Date.UTC(2026, 11, 23, 5, 8),
                issElementsOverride: elements, issUrl: "http://127.0.0.1:9/iss-off" });
            const events = record(r);
            r.view[data.input] = data.value;
            tryVerify(() => events.some(e => e.kind === "U"), 5000);
            const first = events.findIndex(e => e.kind === "U");
            compare(events[first].window, none, "nothing drawn from the first update on");
            compare(events.slice(0, first).filter(e => e.kind === "-").length, 8, "released by the first update");
            tryVerify(() => r.view.ready && !r.view.bodySwitchPending, 30000);
            wait(300);
            compare(held(r), []);
            compare(r.layer.filesRequested, 8, "nothing is requested there");
            log = null;
            r.view[data.input] = data.back;
            waitWindow(r);
            compare(r.layer.filesRequested, 16);
            compare(r.view.detailWindow, Qt.vector4d(2, 2, 0, 1));
        }

        function test_issModelAfterTiles_data() {
            const rows = [];
            for (const view of ["issChase", "issAbove"])
                for (const tiles of [true, false])
                    rows.push({ tag: view + (tiles ? ", tiles shown" : ", no tiles"), view: view, tiles: tiles });
            return rows;
        }

        function test_issModelAfterTiles(data) {
            const props = { clockStart: Date.UTC(2026, 11, 23, 5, 8), issUrl: "http://127.0.0.1:9/iss-off",
                issElementsOverride: Reference.ELEMENT_SETS.find(s => s.source === "celestrak-1.raw").elements };
            const r = data.tiles ? createShown("grey", props) : create(props), events = [];
            drainFrames();
            r.scheduler.updateCountChanged.connect(() => note({ kind: "U", held: held(r).length, model: findChild(r.view, "issModel") !== null }));
            log = events;
            r.view.view = data.view;
            tryVerify(() => findChild(r.view, "issModel") !== null && findChild(r.view, "issModel").shown, 30000, "the model is shown");
            log = null;
            const updates = events.filter(e => e.kind === "U"), order = events.map(e => e.kind + (e.model ? "(model)" : "")).join(" ");
            console.log(data.tag + ": " + order);
            verify(updates.every(e => e.held === 0), "the tiles are released by the first update");
            compare(updates.findIndex(e => e.model), data.tiles ? 1 : 0, "the update that creates the model: " + order);
            if (data.tiles) {
                const between = events.slice(events.indexOf(updates[0]), events.indexOf(updates[1])), sync = between.findIndex(e => e.kind === "sync");
                verify(sync > 0 && between.findIndex((e, i) => i > sync && e.kind === "swap") > 0, "a frame gives the tiles up first: " + order);
            }
            // The frame with the model's first pose asks for one more, because a layer has changed.
            drainFrames();
            verifyQuiet(r, "with the model shown");
        }

        function cleanupTestCase() {
            compare(JSON.stringify(OrbitAgent.sharedAgent.requestLog), "[]", "an orbit was requested");
        }
    }
}
