// SPDX-License-Identifier: MIT
// Headless pacing tests of the detail window's tiles and of the two relief pictures in the assembled EarthView
// (build/package) under Mesa llvmpipe on Xvfb: when a view requests the files of a window, in which order it releases
// and loads them and the pictures, and what that costs in scheduler updates and frames (docs/pacing.md "The detail
// window"). The folders are generated (tests/render/detail-fixtures.mjs, in build/pacing/fixtures/detail/):
// - switching the tiles on costs three updates: the one asked for, the one that draws the small relief picture in place
//   of the fine one, and the one that shows the window; switching them off costs three: the one that releases the
//   tiles, the one that requests the fine picture and the one that draws it in place of the small one. Two updates share
//   a frame when what the second one waits for has loaded before the first one's frame is drawn;
// - in every recorded case the fine picture is never held while a tile is, and a tile is requested after the fine
//   picture's release, and the fine picture after the tiles' release, only once a frame synchronised after that
//   release has been swapped;
// - replacing a window leaves the small picture alone: the update that notices the move releases the tiles that leave,
//   a frame synchronised after it is swapped, only then the new files are requested, and one more update shows them; the
//   same for a jump, a change of rows, another folder, tiles switched off and on, and a close view left and entered
//   again before a frame was drawn;
// - a view that starts with tiles wanted never asks for the fine picture, one that starts or comes back to the Earth in
//   a view without tiles never for the small one, also when it is created paused;
// - nothing is drawn while paused, whatever arrives or changes; the resume's update takes up what has arrived;
// - a move, another folder, the switch and another body while the small picture loads;
// - a relief picture that cannot be read gives one warning and leaves the other one drawn; without the small one no tile
//   is requested;
// - a camera flight loads only the window it ends on;
// - an orbit shows tiles up to 1 °/s, one revolution loads 24 files for 6 windows;
// - a missing, an incomplete and a damaged folder are not asked again until an input changes; a folder removed
//   while in use (by the loopback server tests/clouds/server.mjs, its address in build/pacing/server.mjs)
//   leaves the window shown and lets the next one fall back; after each the fine picture is back;
// - a folder whose path has "#", "?", "%", a space or a letter like "ž" (fixtures/detail-paths/) shows its window at
//   the same cost, and an incomplete or a missing one there falls back like any other;
// - two views hold their own windows and their own relief pictures;
// - the update that enters another body, the Sun, the Earth & Moon view or an ISS view releases the tiles;
// - the station's model comes with the update that enters an ISS view, or, when that update releases tiles, with one more
//   update after a frame synchronised after the release has been swapped.
// The same small file stands for both relief pictures, except where the loopback server keeps one of them back until the
// test lets it go. The clock stands still. An orbit is moved by setting the clock, which moves the camera without a flight and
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
        // drawn), "sync" and "swap" a frame of the window, "+" and "-" a tile's file requested and released, "fine+",
        // "fine-", "small+" and "small-" the same for the two relief pictures.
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
        // orbit of 0.4 °/s whose clock stands still: { view, scheduler, layer, images, fine, small }. Tiles only with props.
        function create(props) {
            const r = instantiate(props);
            tryVerify(() => r.view.ready, 30000, "the view did not become ready");
            drainFrames();
            return r;
        }

        // The same, right after its creation: nothing has loaded and no event has been delivered.
        function instantiate(props) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const view = createTemporaryObject(component, root, Object.assign({ width: 192, height: 108, pixelWidth: 3840, pixelHeight: 2160,
                view: "horizon", lat: 20, lon: 13, motion: "orbit", orbitSpeed: 0.4, timeScale: 0, clockStart: t0, cloudMode: "off", nightSky: false,
                solarEclipse: false, lunarEclipse: false, dayMap: fixture("grey.png"), nightMap: fixture("night-black.png"),
                normalSpecularMap: fixture("flat.png") }, props));
            verify(view, "EarthView could not be instantiated");
            const r = { view: view, scheduler: findChild(view, "redrawScheduler"), layer: findChild(view, "detailTiles"), images: {},
                fine: findChild(view, "normalSpecularImage"), small: findChild(view, "coarseReliefImage") };
            verify(r.fine && r.small, "the relief pictures were not found");
            for (const name of imageNames) {
                r.images[name] = findChild(view, name);
                verify(r.images[name], name + " not found");
            }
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

        // The relief pictures held: "fine", "small", "fine small" or "".
        function pictures(r) {
            return [[r.fine, "fine"], [r.small, "small"]].filter(p => p[0].source.toString() !== "").map(p => p[1]).join(" ");
        }

        // Waits until the globe is drawn with this relief picture alone.
        function waitPicture(r, name) {
            const image = r[name], effect = findChild(r.view, "earthEffect");
            tryVerify(() => pictures(r) === name && image.status === Image.Ready && effect.normalSpecularMap === image && r.view.ready, 30000,
                "drawn with the " + name + " picture alone");
        }

        // Moves the orbit by degrees of longitude from where the view was created, in one update.
        function orbitTo(r, degrees) {
            r.view.clockStart = t0 + degrees / 0.4 * 1000;
        }

        // Records the view's events from now on.
        function record(r) {
            log = [];
            if (r.watched)
                return log;
            r.watched = true;
            for (const name of imageNames) {
                const image = r.images[name];
                image.sourceChanged.connect(() => noteWith(r, { kind: image.source.toString() !== "" ? "+" : "-", name: name, held: held(r).length,
                    drawn: image.parent !== null }));
            }
            for (const name of ["fine", "small"])
                r[name].sourceChanged.connect(() => noteWith(r, { kind: name + (r[name].source.toString() !== "" ? "+" : "-"), drawn: r[name].parent !== null }));
            r.scheduler.updateCountChanged.connect(() => noteWith(r, { kind: "U", window: drawn(r), shown: r.view.detailShown }));
            return log;
        }

        // Notes an event of a view with whether the fine picture and a tile are held together then.
        function noteWith(r, event) {
            event.both = r.fine.source.toString() !== "" && held(r).length > 0;
            note(event);
        }

        // Ends the recording: the fine picture and tiles were never held together, and neither was requested before a frame
        // synchronised after the release of the other had been swapped.
        function finish(events, tag) {
            log = null;
            verify(events.every(e => !e.both), tag + ": the fine picture and a tile are held together");
            verifyWait(events, "fine-", "+", tag + ": a tile requested before the fine picture's texture has been given up");
            verifyWait(events, "-", "fine+", tag + ": the fine picture requested before the tiles' textures have been given up");
        }

        // Between the release of something drawn and the request there is a frame synchronised and swapped. A request made in
        // the same turn as the release can be noted before it.
        function verifyWait(events, release, request, message) {
            let awaited = "", requested = false;
            for (const e of events) {
                requested = !["U", "sync", "swap"].includes(e.kind) && (requested || e.kind === request);
                if (e.kind === release && e.drawn) {
                    verify(!requested, message);
                    awaited = "sync";
                } else if (e.kind === awaited)
                    awaited = awaited === "sync" ? "swap" : "";
                else if (e.kind === request)
                    compare(awaited, "", message);
            }
        }

        // What was requested of the relief pictures and given up, in order.
        function reliefEvents(events) {
            return events.map(e => e.kind).filter(k => /^(fine|small)/.test(k)).join(" ");
        }

        // The loopback server's behaviour for a prefix, whose map is a picture that it can keep back (tests/clouds/server.mjs).
        function control(prefix, behaviour) {
            const xhr = new XMLHttpRequest();
            xhr.open("POST", Server.BASE + "/_control/" + prefix);
            xhr.send(JSON.stringify(behaviour));
            tryVerify(() => xhr.readyState === XMLHttpRequest.DONE, 5000);
            compare(xhr.status, 200, xhr.responseText);
        }

        function served(prefix) {
            return Server.BASE + "/" + prefix + "/images/1024x512/clouds.jpg";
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

        // The same where two updates may share a frame: from least frames to one for each update.
        function compareRange(actual, updates, least, message) {
            console.log(message + ": " + actual.updates + " updates, " + actual.frames + " frames");
            compare(actual.updates, updates, message + ": updates");
            verify(actual.frames >= least && actual.frames <= updates, message + ": " + actual.frames + " frames");
        }

        // A window where none was: the update asked for, the one that draws the small relief picture, a frame, and the one
        // that shows the window. The first two share a frame when the picture has loaded before it is drawn.
        function compareFirst(actual, message) {
            compareRange(actual, 3, 2, message);
        }

        // The tiles go: the update that releases them, a frame, the one that requests the fine relief picture and the one that
        // draws it, which may share a frame.
        function compareGone(actual, message) {
            compareRange(actual, 3, 2, message);
        }

        // --- The first window -----------------------------------------------------------

        function test_firstWindow() {
            const r = create({});
            compare(r.layer.filesRequested, 0);
            compare(findChild(r.view, "detailTileNone").status, Image.Null);
            waitPicture(r, "fine");
            const events = record(r);
            const c = cost(r, () => {
                r.view.detailTileBase = folder("grey");
                r.view.detailTiles = true;
            }, () => r.view.detailShown);
            compareFirst(c, "switched on");
            finish(events, "switched on");
            compare(reliefEvents(events), "small+ fine-");
            waitPicture(r, "small");
            compare(r.view.detailWindow, Qt.vector4d(2, 2, 0, 1));
            compare(r.layer.filesRequested, 8);
            compare(held(r), filesOf(2, 0));
            verifyQuiet(r, "with the window shown");

            // Off: the update that is asked for releases the tiles.
            const back = record(r);
            const off = cost(r, () => { r.view.detailTiles = false; }, () => pictures(r) === "fine");
            compareGone(off, "switched off");
            finish(back, "switched off");
            compare(reliefEvents(back), "fine+ small-");
            waitPicture(r, "fine");
            compare(held(r), []);
            compare(r.view.detailWindow, none);
            // On again without a folder: nothing is requested and nothing is wrong.
            r.view.detailTileBase = "";
            r.view.detailTiles = true;
            wait(300);
            compare(r.layer.filesRequested, 8);
            verify(!r.layer.failed);
            compare(pictures(r), "fine");
        }

        // --- The relief picture at the start and after another body ---------------------------

        // Only what the view shows is asked for, from the first request on, which a view created paused makes too. The zoom is
        // that of a close view everywhere but in Whole Earth.
        function test_firstPicture_data() {
            const chase = { zoom: 4.2, clockStart: Date.UTC(2026, 11, 23, 5, 8), issUrl: "http://127.0.0.1:9/iss-off",
                issElementsOverride: Reference.ELEMENT_SETS.find(s => s.source === "celestrak-1.raw").elements };
            const rows = [];
            for (const paused of [false, true])
                for (const c of [{ tag: "horizon", props: {}, tiles: true }, { tag: "iss-chase", props: Object.assign({ view: "issChase" }, chase) },
                        { tag: "earth-moon", props: { view: "earthMoon", zoom: 4.2 } }, { tag: "whole-earth", props: { view: "wholeEarth" } },
                        { tag: "fast-orbit", props: { orbitSpeed: 3 } }])
                    rows.push({ tag: c.tag + (paused ? ", created paused" : ""), props: c.props, tiles: c.tiles === true, paused: paused });
            return rows;
        }

        function test_firstPicture(data) {
            const r = instantiate(Object.assign({ detailTiles: true, detailTileBase: folder("grey"), pauseRequested: data.paused }, data.props));
            const wanted = data.tiles ? "small" : "fine", events = record(r);
            compare(pictures(r), wanted, "the first request");
            if (data.paused) {
                tryVerify(() => r[wanted].status === Image.Ready, 30000, "a view created paused loads its maps");
                wait(300);
                compare(r.scheduler.updateCount, 0);
                r.view.pauseRequested = false;
            }
            if (data.tiles)
                waitWindow(r);
            waitPicture(r, wanted);
            wait(300);
            finish(events, data.tag);
            compare(reliefEvents(events), "", "no other request");
            compare(r.layer.filesRequested, data.tiles ? 8 : 0);
        }

        // A close view that starts with a folder that cannot be used ends with the fine picture.
        function test_firstFolderUnusable_data() {
            return [{ tag: "nowhere" }, { tag: "incomplete" }, { tag: "damaged" }, { tag: "sizes" }];
        }

        function test_firstFolderUnusable(data) {
            expectWarnings(data.tag);
            const r = instantiate({ lon: 73, detailTiles: true, detailTileBase: folder(data.tag) }), events = record(r);
            tryVerify(() => r.layer.failed, 30000, "refused");
            waitPicture(r, "fine");
            finish(events, data.tag);
            compare(held(r), []);
            verifyQuiet(r, "afterwards");
        }

        // Back from Mars, whose update has released both pictures, the Earth asks for the one it is seen with.
        function test_pictureAfterMars_data() {
            return [{ tag: "horizon", view: "horizon", picture: "small" }, { tag: "whole-earth", view: "wholeEarth", picture: "fine" },
                { tag: "earth-moon", view: "earthMoon", picture: "fine" }];
        }

        function test_pictureAfterMars(data) {
            const r = createShown("grey", { bodyMapBase: fixture("set-0/planets/") });
            r.view.body = "mars";
            tryVerify(() => r.view.ready && r.view.shownBody === "mars" && !r.view.bodySwitchPending, 30000);
            compare(pictures(r), "");
            compare(held(r), []);
            r.view.view = data.view;
            wait(100);
            const events = record(r);
            r.view.body = "earth";
            waitPicture(r, data.picture);
            if (data.picture === "small")
                waitWindow(r);
            wait(300);
            finish(events, data.tag);
            compare(reliefEvents(events), data.picture + "+", "the only request");
        }

        // --- While the small picture loads ---------------------------------------------------

        // The server keeps the small picture back, and meanwhile something else happens: a window that is still wanted
        // comes, with the files of the place it is wanted for, and otherwise the fine picture stays, or goes with the Earth.
        function test_changedBeforeTheRoom_data() {
            return [
                { tag: "moved", change: r => orbitTo(r, 60), win: [3, 0] },
                { tag: "another-folder", change: r => { r.view.detailTileBase = folder("colours"); }, win: [2, 0] },
                { tag: "missing-folder", change: r => { r.view.detailTileBase = folder("nowhere"); }, picture: "fine" },
                { tag: "switched-off", change: r => { r.view.detailTiles = false; }, picture: "fine" },
                { tag: "switched-off-and-on", change: r => { r.view.detailTiles = false; r.scheduler.update(); r.view.detailTiles = true; }, win: [2, 0] },
                { tag: "earth-moon", change: r => { r.view.view = "earthMoon"; }, picture: "fine" },
                { tag: "mars", change: r => { r.view.body = "mars"; }, picture: "" },
                { tag: "another-picture", change: r => { r.view.coarseReliefMap = fixture("flat.png"); }, win: [2, 0] }
            ];
        }

        function test_changedBeforeTheRoom(data) {
            const prefix = "relief-" + data.tag;
            control(prefix, { holdMap: true });
            const r = create({ coarseReliefMap: served(prefix), bodyMapBase: fixture("set-0/planets/") }), events = record(r);
            r.view.detailTileBase = folder("grey");
            r.view.detailTiles = true;
            tryVerify(() => pictures(r) === "fine small", 30000, "the small picture is requested");
            wait(100);
            compare(r.layer.filesRequested, 0, "no tile before the small picture is drawn");
            data.change(r);
            wait(300);
            control(prefix, { holdMap: false });
            if (data.win) {
                waitWindow(r);
                compare(r.view.detailWindow, Qt.vector4d(data.win[0], 2, data.win[1], 1));
                waitPicture(r, "small");
            } else {
                if (data.picture === "")
                    tryVerify(() => r.view.ready && r.view.shownBody === "mars" && !r.view.bodySwitchPending, 30000);
                else
                    waitPicture(r, data.picture);
                wait(300);
                compare(pictures(r), data.picture);
                compare(events.filter(e => e.kind === "fine-").length, data.picture === "" ? 1 : 0, "the fine picture's releases");
            }
            finish(events, data.tag);
            compare(r.layer.filesRequested, data.win ? 8 : 0);
            verifyQuiet(r, "afterwards");
        }

        // --- Relief pictures that cannot be read ----------------------------------------------

        // Our warning, and Qt's own line.
        function expectNoPicture() {
            ignoreWarning(/ReliefMap: the picture .*no-such-picture\.png cannot be read/);
            ignoreWarning(/QML \w+: Cannot open: .*no-such-picture\.png/);
        }

        // Without the small picture there are no tiles, because the fine one and tiles together exceed the budget.
        function test_smallPictureUnreadable() {
            const r = create({ coarseReliefMap: fixture("no-such-picture.png") }), events = record(r);
            expectNoPicture();
            const c = cost(r, () => {
                r.view.detailTileBase = folder("grey");
                r.view.detailTiles = true;
            }, () => reliefEvents(events) === "small+ small-");
            compareCost(c, 1, 1, "switched on without a small picture");
            waitPicture(r, "fine");
            for (const degrees of [60, 180])
                compareCost(cost(r, () => orbitTo(r, degrees), () => r.scheduler.timeMs === r.view.clockStart), 1, 1, "moved by " + degrees + "°");
            finish(events, "no small picture");
            compare(reliefEvents(events), "small+ small-", "not asked for again");
            compare(r.layer.filesRequested, 0);
            verify(!r.view.detailShown);
            // The switch asks again, and another URL brings the window.
            expectNoPicture();
            const again = record(r);
            r.view.detailTiles = false;
            r.scheduler.update();
            r.view.detailTiles = true;
            tryVerify(() => reliefEvents(again) === "small+ small-", 30000, "asked for again");
            r.view.coarseReliefMap = fixture("flat.png");
            waitWindow(r);
            waitPicture(r, "small");
            finish(again, "with a small picture");
        }

        // The tiles go, and the fine picture cannot be read: the small one stays drawn.
        function test_finePictureUnreadable() {
            const r = createShown("grey", { normalSpecularMap: fixture("no-such-picture.png"), coarseReliefMap: fixture("flat.png") }), events = record(r);
            waitPicture(r, "small");
            expectNoPicture();
            const c = cost(r, () => { r.view.detailTiles = false; }, () => reliefEvents(events) === "fine+ fine-");
            compareCost(c, 2, 2, "switched off without a fine picture");
            waitPicture(r, "small");
            compareCost(cost(r, () => orbitTo(r, 60), () => r.scheduler.timeMs === r.view.clockStart), 1, 1, "moved");
            compare(reliefEvents(events), "fine+ fine-", "not asked for again");
            // Tiles again, with the small picture already drawn.
            const on = cost(r, () => { r.view.detailTiles = true; }, () => r.view.detailShown);
            compareRange(on, 2, 1, "switched on");
            finish(events, "no fine picture");
        }

        // The first picture wanted cannot be read: the globe is drawn with the other one, and in a close view without tiles.
        function test_firstPictureUnreadable_data() {
            return [{ tag: "fine", tiles: false, picture: "small" }, { tag: "small", tiles: true, picture: "fine" }];
        }

        function test_firstPictureUnreadable(data) {
            expectNoPicture();
            const missing = fixture("no-such-picture.png"), there = fixture("flat.png");
            const r = instantiate({ detailTiles: data.tiles, detailTileBase: folder("grey"),
                normalSpecularMap: data.tiles ? there : missing, coarseReliefMap: data.tiles ? missing : there }), events = record(r);
            waitPicture(r, data.picture);
            wait(300);
            finish(events, data.tag);
            compare(held(r), []);
            verify(!r.view.detailShown);
            verifyQuiet(r, "with the other picture");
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
            finish(events, data.tag);
            compare(reliefEvents(events), "", "the small picture stays");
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
            finish(events, data.tag);
            compare(reliefEvents(events), "", "the small picture stays");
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
            finish(events, "moved while loading");
            compare(r.view.detailWindow, Qt.vector4d(2, 2, 0, 1));
            compare(held(r), filesOf(2, 0));
            verify(events.every(e => e.kind !== "U" || e.shown || e.window.x === 3 && e.window.y === 1), "the shared column stays drawn");
            verify(events.every(e => e.held === undefined || e.held <= 8));
        }

        // --- Pause --------------------------------------------------------------------------

        // The frames of the updates before a pause: at most one each, and the one that Qt draws whenever a pause stops the
        // scheduler's timer.
        function verifyPauseFrames(count, updates) {
            verify(count >= 1 && count <= updates + 1, count + " frames of the updates before the pause");
        }

        // Nothing is drawn from now, with all frames delivered, until arrives() has brought until() about and 600 ms after.
        function verifyArrival(r, arrives, until, message) {
            drainFrames();
            verify(!until(), message + ": not yet");
            const updates = r.scheduler.updateCount, before = frames;
            arrives();
            tryVerify(until, 30000, message);
            wait(600);
            compare(frames - before, 0, message + ": frames");
            compare(r.scheduler.updateCount - updates, 0, message + ": updates");
        }

        // The small picture arrives in a paused view, which the server keeps back until all frames have been drawn. The
        // resume's update draws it, and the tiles follow.
        function test_smallPictureWhilePaused() {
            control("paused-small", { holdMap: true });
            const r = create({ coarseReliefMap: served("paused-small") }), pause = () => { r.view.pauseRequested = true; };
            r.small.sourceChanged.connect(pause);
            r.view.detailTileBase = folder("grey");
            r.view.detailTiles = true;
            tryVerify(() => r.view.pauseRequested, 30000, "the small picture is requested");
            r.small.sourceChanged.disconnect(pause);
            verifyArrival(r, () => control("paused-small", { holdMap: false }), () => r.small.status === Image.Ready, "the small picture arrives");
            compare(pictures(r), "fine small", "nothing is released");
            compare(r.layer.filesRequested, 0);
            const events = record(r);
            const c = cost(r, () => { r.view.pauseRequested = false; }, () => r.view.detailShown);
            finish(events, "resumed");
            compareCost(c, 2, 2, "the resume and the window");
            compare(reliefEvents(events.slice(0, events.findIndex(e => e.kind === "U"))), "fine-", "the resume's update draws the small picture");
        }

        // The tiles arrive in a paused view that holds the small picture. They are given up and requested again once all
        // frames have been drawn; the layer is told here what an update would tell it, because none runs while the view is paused.
        function test_tilesWhilePaused() {
            const r = create({}), pause = () => { r.view.pauseRequested = true; };
            r.layer.filesRequestedChanged.connect(pause);
            r.view.detailTileBase = folder("grey");
            r.view.detailTiles = true;
            tryVerify(() => r.view.pauseRequested, 30000, "the tiles are requested");
            r.layer.filesRequestedChanged.disconnect(pause);
            waitPicture(r, "small");
            r.layer.commit(null, 0, 0, "");
            compare(held(r), []);
            verifyArrival(r, () => r.layer.commit(r.scheduler.targetCamera, r.view.pixelWidth, r.view.pixelHeight, folder("grey")),
                () => r.layer.loaded, "the tiles arrive");
            compare(r.view.detailWindow, none);
            const c = cost(r, () => { r.view.pauseRequested = false; }, () => r.view.detailShown);
            compareCost(c, 1, 1, "the resume");
            compare(r.layer.filesRequested, 16);
        }

        // The fine picture arrives in a view that was paused after its request.
        function test_finePictureWhilePaused() {
            const r = createShown("grey", { normalSpecularMap: served("paused-fine"), coarseReliefMap: fixture("flat.png") });
            control("paused-fine", { holdMap: true });
            const pause = () => { r.view.pauseRequested = true; };
            r.fine.sourceChanged.connect(pause);
            r.view.detailTiles = false;
            tryVerify(() => r.view.pauseRequested, 30000, "the fine picture is requested");
            r.fine.sourceChanged.disconnect(pause);
            verifyArrival(r, () => control("paused-fine", { holdMap: false }), () => r.fine.status === Image.Ready, "the fine picture arrives");
            compare(pictures(r), "fine small", "nothing is released");
            const c = cost(r, () => { r.view.pauseRequested = false; }, () => pictures(r) === "fine");
            compareCost(c, 1, 1, "the resume");
            waitPicture(r, "fine");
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
            compare(r.scheduler.updateCount - updates, 2, "only the update asked for and the one that draws the small picture");
            verifyPauseFrames(frames - before, 2);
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
            compare(r.scheduler.updateCount - updates, 2);
            compare(frames - drained, 0);

            const c = cost(r, () => { r.view.pauseRequested = false; }, () => r.view.detailShown);
            compareCost(c, 1, 1, "the resume");
            compare(r.layer.filesRequested, 8, "nothing was loaded again");
        }

        // Paused in the update that releases tiles: its frame is still drawn, then the next tiles load, and the
        // resume shows them. With a tile that cannot be read, the shared column stays drawn until the resume, after which the
        // fine picture comes back.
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
            verifyPauseFrames(frames - before, 1);
            compare(r.view.detailWindow, Qt.vector4d(3, 1, 0, 1), "the shared column stays");
            const events = record(r);
            const c = cost(r, () => { r.view.pauseRequested = false; }, () => fails ? pictures(r) === "fine" : r.view.detailShown);
            finish(events, data.tag);
            if (fails)
                compareGone(c, "the resume");
            else
                compareCost(c, 1, 1, "the resume");
            waitPicture(r, fails ? "fine" : "small");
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
            waitPicture(r, "fine");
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
            waitPicture(r, "fine");
            finish(events, "to Whole Earth");
            compare(reliefEvents(events), "fine+ small-");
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
            const up = cost(r, () => { r.view.orbitSpeed = 3; }, () => pictures(r) === "fine");
            compareGone(up, "raised to 3 °/s");
            compare(held(r), []);
            compare(r.view.detailWindow, none);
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

        // The view looks at the window of the columns 3 and 4, which has the tile that is damaged or of another size. A folder
        // that lacks files is found out before the fine picture is given up, a tile only once the small one is drawn: then
        // one update draws the small picture, one requests the fine one and one draws that.
        function test_unusableFolder_data() {
            return [{ tag: "nowhere", files: 0 }, { tag: "incomplete", files: 0 }, { tag: "damaged", files: 8 }, { tag: "sizes", files: 8 }];
        }

        function test_unusableFolder(data) {
            const r = create({ lon: 73 }), events = record(r);
            expectWarnings(data.tag);
            const c = cost(r, () => {
                r.view.detailTileBase = folder(data.tag);
                r.view.detailTiles = true;
            }, () => r.layer.failed && pictures(r) === "fine");
            finish(events, data.tag);
            if (data.files === 0)
                compareCost(c, 1, 1, "a folder that lacks files costs the update asked for");
            else
                compareRange(c, 4, 2, "a tile that cannot be used");
            compare(reliefEvents(events), data.files === 0 ? "" : "small+ fine- fine+ small-");
            waitPicture(r, "fine");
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
            waitPicture(r, "fine");
            // Another folder: tried, and shown.
            r.view.detailTileBase = folder("grey");
            waitWindow(r);
            waitPicture(r, "small");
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

        // The next window has the damaged tile: the shared column goes with one update of its own, and two more bring the fine
        // picture back.
        function test_damagedNextWindow() {
            const r = createShown("damaged", {}), events = record(r);
            expectDamage();
            const c = cost(r, () => orbitTo(r, 60), () => r.layer.failed && pictures(r) === "fine");
            finish(events, "the damaged next window");
            compareRange(c, 4, 3, "the move, the release of the shared column and the fine picture");
            compare(events.filter(e => e.kind === "U").map(e => e.window.y), [1, 0, 0, 0]);
            compare(held(r), []);
            waitPicture(r, "fine");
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
            const events = record(r);
            const c = cost(r, () => orbitTo(r, 60), () => r.layer.failed && pictures(r) === "fine");
            finish(events, "the folder removed");
            compareRange(c, 4, 3, "the next window falls back");
            compare(r.layer.filesRequested, 8);
            compare(held(r), []);
            waitPicture(r, "fine");
        }

        // --- Two views ------------------------------------------------------------------------

        function test_twoViews() {
            const a = createShown("grey", {}), b = create({ x: 192, lon: 133 });
            waitPicture(a, "small");
            waitPicture(b, "fine");
            const updates = a.scheduler.updateCount;
            const first = cost(b, () => {
                b.view.detailTileBase = folder("grey");
                b.view.detailTiles = true;
            }, () => b.view.detailShown);
            compareFirst(first, "the second view's window");
            compare(a.scheduler.updateCount, updates, "no update of the first view");
            waitPicture(a, "small");
            waitPicture(b, "small");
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
            // The first one without tiles: each holds the picture that the other held at the start.
            a.view.pauseRequested = false;
            drainFrames();
            const others = b.scheduler.updateCount;
            compareGone(cost(a, () => { a.view.detailTiles = false; }, () => pictures(a) === "fine"), "the first view's tiles go");
            compare(b.scheduler.updateCount, others, "no update of the second view");
            waitPicture(a, "fine");
            waitPicture(b, "small");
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
            if (data.input === "body")
                compare(pictures(r), "", "another body holds no relief picture");
            else
                waitPicture(r, "fine");
            wait(300);
            compare(held(r), []);
            compare(r.layer.filesRequested, 8, "nothing is requested there");
            r.view[data.input] = data.back;
            waitWindow(r);
            waitPicture(r, "small");
            finish(events, data.tag);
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
            waitPicture(r, "fine");
            // The frame with the model's first pose asks for one more, because a layer has changed.
            drainFrames();
            verifyQuiet(r, "with the model shown");
        }

        function cleanupTestCase() {
            compare(JSON.stringify(OrbitAgent.sharedAgent.requestLog), "[]", "an orbit was requested");
        }
    }
}
