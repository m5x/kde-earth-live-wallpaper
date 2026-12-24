// SPDX-License-Identifier: MIT
// Aurora tests of the assembled WallpaperView (build/package) against the loopback server started by
// tools/clouds-test.sh (tests/clouds/server.mjs, NOAA's OVATION path under a per-case prefix; its
// address comes from the generated build/clouds/server.mjs). The configuration is a plain JavaScript
// object with the clouds, the Sun's live image, the night sky and the ISS off and Prague as the chosen place;
// the Auroras entry is set per case or left to its default. The wallpaper's aurora URL test input
// points at the case's prefix, so each case's URL (and the agent's state for it) is its own. Before
// a view is shown its clock is stopped (timeScale 0) at an instant inside the fixture's freshness, so
// that staleness cannot hide the grid whatever the host's date. Cases:
// - Auroras at its default (on): nothing while hidden (paused); shown, exactly one GET, the grid
//   committed with the fixture's cap bound and the shader's aurora term on;
// - Auroras off: no request and nothing shown; switched on, exactly one GET and the grid shown;
//   switched off again, the grid released and no further request;
// - another body (Mars, the Sun, the Moon) with the auroras on: no request; switched to the Earth,
//   exactly one GET;
// - the auroras on but never shown (paused): no request, counted once the view's worker has been set up
//   (the reply of an echo worker created after it, tests/clouds/worker-echo.mjs);
// - every request of the aurora agent went to 127.0.0.1, and none was made for the ISS's orbit.
import QtQuick
import QtTest
import "../../build/package/contents/ui/aurora.mjs" as Aurora
import "../../build/package/contents/ui/issorbit.mjs" as OrbitAgent
import "../../build/clouds/server.mjs" as Server
import "../../build/clouds/fixtures/aurora-fixtures.mjs" as Expected

Item {
    id: root

    width: 192
    height: 108

    TestCase {
        id: testCase

        name: "AuroraWallpaper"
        when: windowShown

        // Inside ovation1's freshness: its Forecast Time is 02:45 UTC, so it is shown until 03:15.
        readonly property real t0: Date.UTC(2026, 11, 22, 2, 0, 0)
        readonly property string noaaPath: "/json/ovation_aurora_latest.json"
        // Qt 6.12 logs this once for every WorkerScript it creates; a view showing the Earth with the
        // auroras on creates the aurora layer's worker (AuroraLayer.qml).
        readonly property string workerWarning: "QObject::connect(QJSEngine, QtObject): invalid nullptr parameter"

        function init() {
            failOnWarning(/./);
        }

        Component {
            id: echoComponent

            WorkerScript {
                id: echo
                property var reply: null
                source: "worker-echo.mjs"
                onReadyChanged: if (ready) echo.sendMessage({ echo: 1 })
                onMessage: message => echo.reply = message
            }
        }

        // --- Helpers ------------------------------------------------------------------

        function auroraUrl(prefix) {
            return Server.BASE + "/" + prefix + noaaPath;
        }

        // The view is to create its worker (the forecast is wanted): Qt's warning for it is expected.
        function expectWorker() {
            ignoreWarning(workerWarning);
        }

        // Waits until every worker created or posted to be created so far has been set up: Qt runs them
        // all in one low-priority thread, in the order of their creation, and an overloaded machine runs
        // that thread late. The layer creates its worker in a call posted with Qt.callLater, so the
        // echo worker is created in one posted after it, and its reply comes after the layer's worker.
        function waitWorkersSetUp() {
            const r = { echo: null };
            expectWorker();
            Qt.callLater(() => { r.echo = createTemporaryObject(echoComponent, root); });
            tryVerify(() => r.echo !== null && r.echo.reply !== null, 30000, "the echo worker did not reply");
            compare(JSON.stringify(r.echo.reply), "{\"echo\":1}");
        }

        // A request to the loopback server's log; returns { status, text }.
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
            return r;
        }

        // The forecast requests the server received for the prefix.
        function serverLog(prefix) {
            return JSON.parse(http("GET", "/_log/" + prefix).text);
        }

        // Waits until the server has received count requests for the prefix, then a little longer,
        // and checks that no more arrived.
        function expectRequests(prefix, count, label) {
            tryVerify(() => serverLog(prefix).length >= count, 10000, label + ": expected " + count + " requests, got "
                + JSON.stringify(serverLog(prefix)));
            wait(250);
            compare(serverLog(prefix).length, count, label + ": " + JSON.stringify(serverLog(prefix)));
        }

        // No request for the prefix over ms.
        function expectNone(prefix, ms, label) {
            wait(ms);
            compare(JSON.stringify(serverLog(prefix)), "[]", label);
        }

        function config(entries) {
            return Object.assign({ Clouds: "off", SunLiveImage: false, NightSky: false, Iss: false, PlaceChosen: true,
                PlaceName: "Prague", PlaceLatitude: 50.09, PlaceLongitude: 14.42 }, entries);
        }

        // A WallpaperView inside a holder (shown: whether the holder is visible; hidden, the view is
        // paused) with the configuration's entries and the prefix's aurora URL; its clock stopped at
        // t0 before it can be shown.
        function create(prefix, entries, shown) {
            const holder = createTemporaryQmlObject("import QtQuick; Item { visible: false; width: 192; height: 108 }", root,
                "holder");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/WallpaperView.qml"));
            compare(component.status, Component.Ready, "WallpaperView.qml failed to load: " + component.errorString());
            const wallpaper = createTemporaryObject(component, holder, { width: 192, height: 108, configuration: config(entries),
                auroraUrl: auroraUrl(prefix) });
            verify(wallpaper, "WallpaperView could not be instantiated");
            const view = findChild(wallpaper, "earthView");
            verify(view, "EarthView 'earthView' not found");
            verify(view.paused, "paused while hidden");
            view.timeScale = 0;
            view.clockStart = t0;
            compare(view.auroraUrl, auroraUrl(prefix));
            const r = { holder: holder, wallpaper: wallpaper, view: view, layer: findChild(view, "auroraLayer") };
            if (shown)
                show(r);
            return r;
        }

        function show(r) {
            r.holder.visible = true;
            tryVerify(() => !r.view.paused, 5000, "the view runs once shown");
        }

        function configure(r, entries) {
            r.wallpaper.configuration = config(entries);
        }

        // The grid of ovation1 is committed and the shader's aurora term is on.
        function verifyGridShown(r) {
            tryVerify(() => r.view.auroraGridShown, 30000, "the grid is committed");
            verify(String(r.view.auroraGridSource).indexOf("data:") === 0, "the picture comes from the worker: "
                + String(r.view.auroraGridSource).slice(0, 32));
            verify(Math.abs(r.view.auroraCapBound - Expected.OVATION1.capCos) <= 1e-12,
                "cap bound " + r.view.auroraCapBound + ", expected " + Expected.OVATION1.capCos);
            compare(r.view.auroraObservationMs, Expected.OVATION1.observationMs);
            tryVerify(() => r.view.auroraUniforms.auroraOn === 1, 10000, "the shader's aurora term is on");
        }

        // --- Cases ----------------------------------------------------------------------

        function test_onMakesOneRequestAndShowsTheGrid() {
            const p = "aurorawp-on";
            expectWorker();
            const r = create(p, {}, false);
            verify(r.view.auroras, "on by default");
            expectNone(p, 1000, "no request while hidden");
            verify(!r.layer.active, "the layer takes no part while paused");
            show(r);
            expectRequests(p, 1, "shown");
            compare(serverLog(p)[0].method, "GET");
            compare(serverLog(p)[0].path, "/" + p + noaaPath);
            verifyGridShown(r);
            wait(1000);
            compare(serverLog(p).length, 1, "still exactly one request");
        }

        function test_offMakesNone() {
            const p = "aurorawp-off";
            const r = create(p, { Auroras: false }, true);
            verify(!r.view.auroras);
            expectNone(p, 1000, "no request with the auroras off");
            verify(!r.layer.active);
            verify(!r.view.auroraGridShown, "nothing shown");
            expectWorker();
            configure(r, { Auroras: true });
            verify(r.view.auroras, "the entry reaches the view");
            expectRequests(p, 1, "switched on");
            verifyGridShown(r);
            configure(r, { Auroras: false });
            tryVerify(() => !r.view.auroraGridShown, 10000, "the grid is released");
            compare(String(r.view.auroraGridSource), "");
            wait(1000);
            compare(serverLog(p).length, 1, "no further request");
        }

        function test_otherBodyMakesNone_data() {
            return [{ tag: "mars", body: "mars" }, { tag: "sun", body: "sun" }, { tag: "moon", body: "moon" }];
        }

        function test_otherBodyMakesNone(data) {
            const p = "aurorawp-" + data.body;
            const r = create(p, { Body: data.body, Auroras: true }, true);
            verify(r.view.auroras, "the entry is read whatever the body");
            tryVerify(() => r.view.ready && r.view.shownBody === data.body, 30000, data.body + " is shown");
            expectNone(p, 1000, "no request with " + data.body);
            verify(!r.layer.active, "the layer takes no part with " + data.body);
            expectWorker();
            configure(r, { Body: "earth", Auroras: true });
            tryVerify(() => r.view.ready && r.view.shownBody === "earth", 30000, "the Earth is shown");
            expectRequests(p, 1, "back to the Earth");
        }

        function test_pausedMakesNone() {
            const p = "aurorawp-paused";
            expectWorker();
            const r = create(p, { Auroras: true }, false);
            verify(r.view.auroras);
            waitWorkersSetUp();
            expectNone(p, 1500, "no request while paused");
            verify(!r.layer.active, "the layer takes no part while paused");
            verify(!r.view.auroraGridShown);
        }

        // Every aurora request went to the loopback server, and none was made for the ISS's orbit.
        function cleanupTestCase() {
            const log = Aurora.sharedAgent.requestLog;
            for (const e of log)
                verify(e.url.indexOf(Server.BASE + "/") === 0, "a request left the loopback server: " + JSON.stringify(e));
            compare(JSON.stringify(OrbitAgent.sharedAgent.requestLog), "[]", "requests for the ISS's orbit were made");
        }
    }
}
