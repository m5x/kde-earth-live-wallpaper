// SPDX-License-Identifier: MIT
// Live-cloud tests of the assembled WallpaperView (build/package) against the loopback server started by
// tools/clouds-test.sh (tests/clouds/server.mjs, the live maps' paths under a per-case prefix; its address
// comes from the generated build/clouds/server.mjs). The configuration is a plain JavaScript object with the
// Sun's live image, the night sky, the auroras and the ISS off and Prague Castle as the chosen place; the
// FineClouds, View and fine-tuning entries are set per case. The addresses of the other live data are a closed
// loopback port, so an ISS view flies its fallback orbit. The live maps' base URL, the check offset and the clock,
// which stands still, are set on the wallpaper's EarthView while it is hidden and so paused. The maps served are small
// (tests/clouds/cloud-fixtures.mjs): the packed picture is 1024 texels wide, and 512 where a view shows the
// 8192x4096 map's at half its size. Cases:
// - FineClouds false, started in Close-up: one GET, of the 4096x2048 map;
// - FineClouds false, through every view of the settings page and a fine-tuned zoom of 4, in two windows: one GET a
//   window, never of the 8192x4096 map, and live clouds in every view;
// - no FineClouds entry, and values that are not a boolean: Close-up asks for the 8192x4096 map;
// - switched off in Close-up: the same picture at half its size, no request in the window, the 4096x2048 map in the next
//   one; switched on again: one GET of the 8192x4096 map; live clouds are shown throughout;
// - switched while paused: no request, no update and no frame until the resume, which then shows or asks for the other size;
// - every request of the hub went to the loopback server.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/clouds.mjs" as Clouds
import "../../build/package/contents/ui/config.mjs" as Config
import "../../build/clouds/server.mjs" as Server

Item {
    id: root

    width: 192
    height: 108

    // Keeps a timer of the process running, so that a pause draws no frame of its own (tst_liveclouds.qml).
    Timer {
        interval: 3600000
        running: true
    }

    TestCase {
        id: testCase

        name: "CloudsWallpaper"
        when: windowShown

        readonly property real minute: 60 * 1000
        readonly property real windowMs: Clouds.WINDOW_MS
        // A window start: 2024-06-20 00:00 UTC.
        readonly property real t0: Date.UTC(2024, 5, 20, 0, 0, 0)
        readonly property real offset: 25 * 60 * 1000
        readonly property string closedPort: "http://127.0.0.1:9/"

        property int framesSeen: 0
        Connections {
            target: root.Window.window
            function onFrameSwapped() {
                testCase.framesSeen += 1;
            }
        }

        function init() {
            failOnWarning(/./);
        }

        // --- Helpers ------------------------------------------------------------------

        // Qt 6.12 logs this once for every WorkerScript it creates; the cloud layer creates one for each request.
        function expectWorkers(count) {
            for (let i = 0; i < count; ++i)
                ignoreWarning("QObject::connect(QJSEngine, QtObject): invalid nullptr parameter");
        }

        // A request to the loopback server; returns the answer's text.
        function http(method, path, body) {
            const r = { done: false, status: 0, text: "" };
            const xhr = new XMLHttpRequest();
            xhr.onreadystatechange = function () {
                if (xhr.readyState === XMLHttpRequest.DONE) {
                    r.status = xhr.status;
                    r.text = xhr.responseText;
                    r.done = true;
                }
            };
            xhr.open(method, Server.BASE + path);
            if (body !== undefined)
                xhr.setRequestHeader("Content-Type", "application/json");
            xhr.send(body !== undefined ? JSON.stringify(body) : "");
            tryVerify(() => r.done, 5000, method + " " + path + " did not finish");
            compare(r.status, 200, method + " " + path + ": " + r.text);
            return r.text;
        }

        function control(prefix, behaviour) {
            http("POST", "/_control/" + prefix, behaviour);
        }

        // The map requests the server received for the prefix, "<method> <resolution> <If-None-Match or -> <status>".
        function requests(prefix) {
            return JSON.parse(http("GET", "/_log/" + prefix)).map(e => e.method + " " + e.path.replace(/^.*images\/([0-9x]+)\/clouds\.jpg$/, "$1")
                + " " + (e.ifNoneMatch.replace(/"/g, "") || "-") + " " + e.status);
        }

        // Waits for the last of the expected requests, then a little longer, and checks that they are all.
        function expectRequests(prefix, expected, label) {
            tryVerify(() => requests(prefix).length >= expected.length, 10000, label + ": " + requests(prefix).join(", "));
            wait(250);
            compare(requests(prefix).join(", "), expected.join(", "), label);
        }

        function config(entries) {
            return Object.assign({ Clouds: "live", SunLiveImage: false, NightSky: false, Auroras: false, Iss: false, PlaceChosen: true,
                PlaceName: "Prague Castle", PlaceLatitude: 50.09, PlaceLongitude: 14.40 }, entries);
        }

        // A WallpaperView with the configuration's entries, its live maps under the prefix, its clock standing at the
        // instant t, and shown.
        function create(prefix, t, entries) {
            const holder = createTemporaryQmlObject("import QtQuick; Item { visible: false; width: 192; height: 108 }", root,
                "holder");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/WallpaperView.qml"));
            compare(component.status, Component.Ready, "WallpaperView.qml failed to load: " + component.errorString());
            const wallpaper = createTemporaryObject(component, holder, { width: 192, height: 108, configuration: config(entries),
                sunImageUrl: closedPort + "sdo", auroraUrl: closedPort + "noaa", issUrl: closedPort + "celestrak" });
            verify(wallpaper, "WallpaperView could not be instantiated");
            const view = findChild(wallpaper, "earthView");
            verify(view, "EarthView 'earthView' not found");
            verify(view.paused, "paused while hidden");
            view.liveCloudsBaseUrl = Server.BASE + "/" + prefix + "/images/";
            view.liveCloudCheckOffsetMs = offset;
            view.timeScale = 0;
            view.clockStart = t;
            holder.visible = true;
            tryVerify(() => !view.paused, 5000, "the view runs once shown");
            return { wallpaper: wallpaper, view: view, layer: findChild(view, "cloudLayer"), scheduler: findChild(view, "redrawScheduler") };
        }

        function configure(r, entries) {
            r.wallpaper.configuration = config(entries);
        }

        // The live map's version with the ETag is shown, from the file of the resolution, width texels wide.
        function shows(r, etag, resolution, width) {
            const shown = r.layer.shownPicture;
            return r.view.ready && r.view.liveCloudsShown && shown !== null && shown.etag === etag
                && shown.url.endsWith("/" + resolution + "/clouds.jpg") && r.layer.front.implicitWidth === width;
        }

        function expectShown(r, etag, resolution, width, label) {
            tryVerify(() => shows(r, etag, resolution, width), 30000, label);
        }

        // Records that the live clouds go; their list of moments stays empty while they are shown throughout.
        function watchLiveClouds(r) {
            const gone = [];
            const onChange = () => {
                if (!r.view.liveCloudsShown || !r.layer.cloudsOn)
                    gone.push(r.scheduler.updateCount);
            };
            r.view.liveCloudsShownChanged.connect(onChange);
            r.layer.cloudsOnChanged.connect(onChange);
            return gone;
        }

        // Waits until the scene graph has drawn everything requested so far.
        function drainFrames(window) {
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

        // --- Cases ----------------------------------------------------------------------

        function test_offAsksForTheSmallerMap() {
            const p = "cloudswp-off";
            control(p, { etag: "\"a\"" });
            expectWorkers(1);
            const r = create(p, t0 + 5 * minute, { FineClouds: false, View: "closeUp" });
            verify(!r.view.fineClouds, "the entry reaches the view");
            expectShown(r, "\"a\"", "4096x2048", 1024, "live clouds in Close-up");
            verify(r.scheduler.targetCamera.zoom > 1);
            expectRequests(p, ["GET 4096x2048 - 200"], "Close-up");
        }

        function test_offInEveryView() {
            const p = "cloudswp-views";
            control(p, { etag: "\"a\"" });
            expectWorkers(2);
            const r = create(p, t0 + 5 * minute, { FineClouds: false });
            expectShown(r, "\"a\"", "4096x2048", 1024, "live clouds in Whole Earth");
            const gone = watchLiveClouds(r);
            const settings = Config.CONFIG_VIEWS.map(view => ({ View: view }));
            compare(settings.length, 8);
            settings.push({ FineTuned: true, Zoom: 4 });
            const expected = ["GET 4096x2048 - 200"];
            for (const window of [0, 1]) {
                if (window === 1) {
                    r.view.clockStart = t0 + windowMs + offset;
                    expected.push("GET 4096x2048 a 304");
                    expectRequests(p, expected, "the next window");
                }
                let near = 0;
                for (const entries of settings) {
                    const label = JSON.stringify(entries) + " in window " + window, updates = r.scheduler.updateCount;
                    configure(r, Object.assign({ FineClouds: false }, entries));
                    if (window === 1 || entries !== settings[0])
                        tryVerify(() => r.scheduler.updateCount > updates, 10000, label + ": an update");
                    const issView = entries.View !== undefined && entries.View.startsWith("iss") ? entries.View : "";
                    tryVerify(() => !r.view.flying && r.view.shownIssView === issView, 30000, label + ": the view is shown");
                    if (entries.Zoom !== undefined)
                        compare(r.scheduler.targetCamera.zoom, entries.Zoom);
                    if (r.scheduler.targetCamera.zoom > 1)
                        near += 1;
                    compare(r.layer.resolution, "4096x2048", label);
                    verify(shows(r, "\"a\"", "4096x2048", 1024), label + ": live clouds");
                    compare(requests(p).join(", "), expected.join(", "), label);
                }
                compare(near, 6, "Side View, Close-up, Horizon, the ISS views and the zoom of 4 are near");
            }
            expectRequests(p, expected, "one request a window");
            compare(gone.length, 0, "live clouds throughout");
        }

        function test_onByDefault_data() {
            return [{ tag: "no entry", entries: {} }, { tag: "a string", entries: { FineClouds: "false" } }, { tag: "a number", entries: { FineClouds: 0 } }];
        }

        function test_onByDefault(data) {
            const p = "cloudswp-" + data.tag.replace(" ", "");
            control(p, { etag: "\"a\"" });
            expectWorkers(1);
            const r = create(p, t0 + 5 * minute, Object.assign({ View: "closeUp" }, data.entries));
            expectShown(r, "\"a\"", "8192x4096", 1024, "live clouds in Close-up");
            expectRequests(p, ["GET 8192x4096 - 200"], "Close-up");
        }

        function test_switchedInCloseUp() {
            const p = "cloudswp-switched";
            control(p, { etag: "\"a\"" });
            expectWorkers(3);
            const r = create(p, t0 + 5 * minute, { View: "closeUp" });
            expectShown(r, "\"a\"", "8192x4096", 1024, "the larger map");
            const gone = watchLiveClouds(r);
            configure(r, { View: "closeUp", FineClouds: false });
            expectShown(r, "\"a\"", "8192x4096", 512, "its picture at half its size");
            r.view.clockStart = t0 + windowMs - minute;
            expectRequests(p, ["GET 8192x4096 - 200"], "the rest of the window");

            control(p, { etag: "\"b\"", body: "map2" });
            r.view.clockStart = t0 + windowMs + offset;
            expectShown(r, "\"b\"", "4096x2048", 1024, "the smaller map");
            expectRequests(p, ["GET 8192x4096 - 200", "GET 4096x2048 - 200"], "the next window");

            configure(r, { View: "closeUp", FineClouds: true });
            expectShown(r, "\"b\"", "8192x4096", 1024, "the larger map again");
            expectRequests(p, ["GET 8192x4096 - 200", "GET 4096x2048 - 200", "GET 8192x4096 a 200"], "switched on");
            compare(gone.length, 0, "live clouds throughout");
        }

        function test_switchedWhilePaused() {
            const p = "cloudswp-paused";
            control(p, { etag: "\"a\"" });
            expectWorkers(2);
            const r = create(p, t0 + 5 * minute, { View: "closeUp", FineClouds: false });
            expectShown(r, "\"a\"", "4096x2048", 1024, "the smaller map");
            // Changes the entry while the view is paused, then resumes.
            const change = (fine, expected) => {
                r.view.pauseRequested = true;
                verify(r.view.paused);
                drainFrames(root.Window.window);
                wait(50);
                const updates = r.scheduler.updateCount, frames = testCase.framesSeen, url = r.layer.shownPicture.url;
                configure(r, { View: "closeUp", FineClouds: fine });
                compare(r.view.fineClouds, fine, "the entry reaches the view");
                wait(500);
                compare(r.scheduler.updateCount, updates, "no update while paused");
                compare(testCase.framesSeen, frames, "no frame while paused");
                compare(r.layer.shownPicture.url, url);
                compare(requests(p).join(", "), expected.join(", "), "no request while paused");
                r.view.pauseRequested = false;
            };
            change(true, ["GET 4096x2048 - 200"]);
            expectShown(r, "\"a\"", "8192x4096", 1024, "the larger map after the resume");
            expectRequests(p, ["GET 4096x2048 - 200", "GET 8192x4096 - 200"], "after the resume");
            change(false, ["GET 4096x2048 - 200", "GET 8192x4096 - 200"]);
            expectShown(r, "\"a\"", "8192x4096", 512, "its picture at half its size after the resume");
            expectRequests(p, ["GET 4096x2048 - 200", "GET 8192x4096 - 200"], "switched off, nothing more in the window");
        }

        // Every request for a map went to the loopback server.
        function cleanupTestCase() {
            const log = Clouds.sharedHub.requestLog;
            verify(log.length > 0, "the hub made no request");
            for (const e of log)
                verify(e.url.indexOf(Server.BASE + "/") === 0, "a request left the loopback server: " + JSON.stringify(e));
        }
    }
}
