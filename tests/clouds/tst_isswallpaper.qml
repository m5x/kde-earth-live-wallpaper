// SPDX-License-Identifier: MIT
// Space station tests of the assembled WallpaperView (build/package) against the loopback server started
// by tools/clouds-test.sh (tests/clouds/server.mjs, CelesTrak's path under a per-case prefix; its address
// comes from the generated build/clouds/server.mjs). The configuration is a plain JavaScript object with
// the clouds, the Sun's live image, the night sky and the auroras off and Prague Castle as the chosen
// place; the Iss, IssPath, View and Body entries are set per case or left to their defaults. The
// wallpaper's orbit URL test input points at the case's prefix, so each case's URL (and the agent's state
// for it) is its own. The server serves an element set of the day before the test's instant, at which
// each view's clock is stopped (timeScale 0) before it is shown: then the marker is in front of the globe
// in Whole Earth, and the elements' age does not depend on the host's date. Cases:
// - no Iss and no IssPath entry (the default): no request and nothing drawn, hidden (paused) and shown;
//   Iss switched on alone, exactly one GET of CelesTrak's path and query, and the marker, its label and the
//   path are drawn;
// - Iss on from the start: nothing while hidden; shown, exactly one GET and the same three items;
// - Iss on with IssPath off: the marker without the path; IssPath back at its default, the path without
//   a further request;
// - Iss off: no request and nothing drawn; switched on, one GET and the marker; switched off again,
//   nothing drawn and no further request;
// - Iss off, or without its entry, with an ISS view: exactly one GET and the live orbit, no marker and no label; back in Whole
//   Earth nothing drawn and no further request;
// - another body (Mars, the Sun, the Moon) with the station on, in Whole Earth and with a stored ISS view:
//   no request; switched to the Earth, exactly one GET;
// - the station on but never shown (paused): no request;
// - every request for the orbit went to the loopback server.
import QtQuick
import QtTest
import "../../build/package/contents/ui/issorbit.mjs" as OrbitAgent
import "../../build/clouds/server.mjs" as Server

Item {
    id: root

    width: 192
    height: 108

    TestCase {
        id: testCase

        name: "IssWallpaper"
        when: windowShown

        // The station over the Sahara, in front of the globe seen from above Prague Castle.
        readonly property real t0: Date.UTC(2026, 11, 23, 9, 46, 0)
        readonly property string orbitPath: "/NORAD/elements/gp.php?CATNR=25544&FORMAT=CSV"
        // An answer in CelesTrak's format with the element set of 2026-12-22T13:02:23.767Z
        // (tests/node/fixtures/iss-reference.mjs, source celestrak-1.raw).
        readonly property string answer: "OBJECT_NAME,OBJECT_ID,EPOCH,MEAN_MOTION,ECCENTRICITY,INCLINATION,RA_OF_ASC_NODE,"
            + "ARG_OF_PERICENTER,MEAN_ANOMALY,EPHEMERIS_TYPE,CLASSIFICATION_TYPE,NORAD_CAT_ID,ELEMENT_SET_NO,REV_AT_EPOCH,"
            + "BSTAR,MEAN_MOTION_DOT,MEAN_MOTION_DDOT\r\nISS (ZARYA),1998-067A,2026-12-22T13:02:23.767296,15.49957443,"
            + ".000676,51.6323,87.8343,155.6488,204.4821,0,U,25544,999,60100,.12407E-3,.6E-4,0\r\n"

        function init() {
            failOnWarning(/./);
        }

        // --- Helpers ------------------------------------------------------------------

        function orbitUrl(prefix) {
            return Server.BASE + "/" + prefix + orbitPath;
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

        // The requests for the orbit the server received for the prefix.
        function serverLog(prefix) {
            return JSON.parse(http("GET", "/_log/" + prefix));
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
            return Object.assign({ Clouds: "off", SunLiveImage: false, NightSky: false, Auroras: false, PlaceChosen: true,
                PlaceName: "Prague Castle", PlaceLatitude: 50.09, PlaceLongitude: 14.40 }, entries);
        }

        // A WallpaperView inside a holder (shown: whether the holder is visible; hidden, the view is
        // paused) with the configuration's entries and the prefix's orbit URL; its clock stopped at t0
        // before it can be shown.
        function create(prefix, entries, shown) {
            http("POST", "/_control/" + prefix, { issText: answer });
            const holder = createTemporaryQmlObject("import QtQuick; Item { visible: false; width: 192; height: 108 }", root,
                "holder");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/WallpaperView.qml"));
            compare(component.status, Component.Ready, "WallpaperView.qml failed to load: " + component.errorString());
            const wallpaper = createTemporaryObject(component, holder, { width: 192, height: 108, configuration: config(entries),
                issUrl: orbitUrl(prefix) });
            verify(wallpaper, "WallpaperView could not be instantiated");
            const view = findChild(wallpaper, "earthView");
            verify(view, "EarthView 'earthView' not found");
            verify(view.paused, "paused while hidden");
            view.timeScale = 0;
            view.clockStart = t0;
            compare(view.issUrl, orbitUrl(prefix));
            const r = { holder: holder, wallpaper: wallpaper, view: view };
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

        // Whether the item of IssLayer.qml with the object name exists and is shown.
        function drawn(r, name) {
            const item = findChild(r.view, name);
            return item !== null && item.visible;
        }

        function verifyMarker(r, path) {
            tryVerify(() => drawn(r, "issMarker"), 30000, "the marker is shown");
            verify(drawn(r, "issLabel"), "its label is shown");
            compare(drawn(r, "issPath"), path, "its path");
            verify(r.view.issElements !== null);
        }

        // Nothing of the station is drawn (the layer's loader releases its item with a deferred delete).
        function verifyNothing(r) {
            tryVerify(() => findChild(r.view, "issLayer") === null, 10000, "no marker, label or path");
            compare(r.view.issElements, null, "no elements are held");
        }

        // --- Cases ----------------------------------------------------------------------

        // An install whose user has not asked for the station: CelesTrak is not contacted and nothing is
        // drawn. One switch then brings the station and its path.
        function test_defaultMakesNoneUntilSwitchedOn() {
            const p = "isswp-default";
            const r = create(p, {}, false);
            verify(!r.view.iss, "the station off by default");
            verify(r.view.issPath, "its path on by default");
            expectNone(p, 1000, "no request while hidden");
            show(r);
            tryVerify(() => r.view.ready, 30000, "the Earth is shown");
            expectNone(p, 1000, "no request with the default configuration");
            verifyNothing(r);
            configure(r, { Iss: true });
            expectRequests(p, 1, "switched on");
            compare(serverLog(p)[0].method, "GET");
            compare(serverLog(p)[0].path, "/" + p + orbitPath);
            verifyMarker(r, true);
            wait(1000);
            compare(serverLog(p).length, 1, "still exactly one request");
        }

        function test_onMakesOneRequestAndShowsTheStation() {
            const p = "isswp-on";
            const r = create(p, { Iss: true }, false);
            verify(r.view.iss && r.view.issPath);
            expectNone(p, 1000, "no request while hidden");
            show(r);
            expectRequests(p, 1, "shown");
            compare(serverLog(p)[0].method, "GET");
            compare(serverLog(p)[0].path, "/" + p + orbitPath);
            verifyMarker(r, true);
            wait(1000);
            compare(serverLog(p).length, 1, "still exactly one request");
        }

        function test_pathOff() {
            const p = "isswp-nopath";
            const r = create(p, { Iss: true, IssPath: false }, true);
            verify(r.view.iss && !r.view.issPath);
            verifyMarker(r, false);
            expectRequests(p, 1, "the marker alone");
            configure(r, { Iss: true });
            tryVerify(() => drawn(r, "issPath"), 10000, "the path switched on");
            verify(drawn(r, "issMarker"));
            expectRequests(p, 1, "the path's switch requests nothing");
        }

        function test_offMakesNone() {
            const p = "isswp-off";
            const r = create(p, { Iss: false }, true);
            verify(!r.view.iss);
            tryVerify(() => r.view.ready, 30000, "the Earth is shown");
            expectNone(p, 1000, "no request with the station off");
            verifyNothing(r);
            configure(r, { Iss: true });
            verify(r.view.iss, "the entry reaches the view");
            expectRequests(p, 1, "switched on");
            verifyMarker(r, true);
            configure(r, { Iss: false });
            verifyNothing(r);
            wait(1000);
            compare(serverLog(p).length, 1, "no further request");
        }

        function test_issViewWithTheStationOff_data() {
            const rows = [];
            for (const [view, path] of [["issChase", false], ["issAbove", true]]) {
                rows.push({ tag: view, view: view, path: path, station: { Iss: false } });
                rows.push({ tag: view + "-default", view: view, path: path, station: {} });
            }
            return rows;
        }

        // An ISS view needs the orbit whatever Iss says (off or without an entry) and draws the station
        // itself, not the marker.
        function test_issViewWithTheStationOff(data) {
            const p = "isswp-" + data.tag;
            const r = create(p, Object.assign({ View: data.view }, data.station), true);
            verify(!r.view.iss);
            compare(r.view.issView, data.view);
            expectRequests(p, 1, "the view's orbit");
            tryVerify(() => r.view.shownIssView === data.view && r.view.issLive, 30000, "the view flies the live orbit");
            tryVerify(() => findChild(r.view, "issModel") !== null, 30000, "the station itself is drawn");
            // The model exists before the globe's maps are loaded; the marker, the label and the path are
            // decided by the update that finds the maps, which also shows the globe.
            tryVerify(() => r.view.ready, 30000, "the globe is shown");
            if (data.path)
                tryVerify(() => drawn(r, "issPath"), 30000, "the path is drawn");
            verify(!drawn(r, "issMarker"), "no marker");
            verify(!drawn(r, "issLabel"), "no label");
            compare(drawn(r, "issPath"), data.path, "the path only in Above the ISS");
            configure(r, data.station);
            tryVerify(() => r.view.shownIssView === "", 10000, "back in Whole Earth");
            verifyNothing(r);
            wait(1000);
            compare(serverLog(p).length, 1, "no further request");
        }

        function test_otherBodyMakesNone_data() {
            const rows = [];
            for (const body of ["mars", "sun", "moon"]) {
                for (const view of ["wholeEarth", "issChase"])
                    rows.push({ tag: body + " " + view, body: body, view: view });
            }
            return rows;
        }

        function test_otherBodyMakesNone(data) {
            const p = "isswp-" + data.body + "-" + data.view;
            const r = create(p, { Body: data.body, View: data.view, Iss: true }, true);
            verify(r.view.iss, "the entry is read whatever the body");
            compare(r.view.view, "wholeEarth", "a stored ISS view acts as Whole Earth");
            tryVerify(() => r.view.ready && r.view.shownBody === data.body, 30000, data.body + " is shown");
            expectNone(p, 1000, "no request with " + data.body);
            verifyNothing(r);
            configure(r, { Body: "earth", View: data.view, Iss: true });
            tryVerify(() => r.view.ready && r.view.shownBody === "earth", 30000, "the Earth is shown");
            expectRequests(p, 1, "back to the Earth");
            if (data.view === "wholeEarth")
                verifyMarker(r, true);
            else
                tryVerify(() => r.view.shownIssView === data.view && r.view.issLive, 10000, "the stored view is back");
        }

        function test_pausedMakesNone() {
            const p = "isswp-paused";
            const r = create(p, { Iss: true, View: "issChase" }, false);
            verify(r.view.iss);
            expectNone(p, 1500, "no request while paused");
            compare(r.view.issElements, null);
        }

        // Every request for the orbit went to the loopback server.
        function cleanupTestCase() {
            const log = OrbitAgent.sharedAgent.requestLog;
            for (const e of log)
                verify(e.url.indexOf(Server.BASE + "/") === 0, "a request left the loopback server: " + JSON.stringify(e));
        }
    }
}
