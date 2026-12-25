// SPDX-License-Identifier: MIT
// Tests of the file that keeps the ISS's orbit between two starts (IssStore.qml; docs/iss-data.md "The record"),
// with the assembled EarthView and WallpaperView (build/package) against the loopback server started by
// tools/clouds-test.sh (tests/clouds/server.mjs, CelesTrak's path under a per-case prefix; its address comes from
// the generated build/clouds/server.mjs). Each case has its own prefix and its own file in build/clouds/iss-store/,
// where the script has put the damaged and the unwritable ones. The agent keeps its state for an address as long as
// the QML engine lives, so a start with a record is an address the agent has never seen and a record written before
// the view exists. The records are written here as literal text, so the cases hold the format too. The clocks stand
// still (timeScale 0) at the instant of tests/clouds/tst_isswallpaper.qml, when the marker is in front of the globe.
// A WallpaperView begins hidden, with the station off, until its clock is set: the first look at the record compares
// it with the clock. Cases:
// - no file: one GET; the file then holds the address, the instant and the nine numbers served;
// - a success an hour ago: marker and path, or ISS Chase with Iss off and the live orbit in every ready frame,
//   without a GET, the file unchanged;
// - a success 25 hours ago: the stored set while the one GET is in flight, then the new set, and it is recorded;
// - the station off, or Mars: nothing is read or written, a missing file stays missing; switched on, or back on the
//   Earth, the file is read and written;
// - paused during the request, right after its answer, over several windows and with the clock moved back: nothing is
//   read or written while paused; after the resume the file is read once and the corrected instant written once;
// - another process's success or refusal written to the file during such a pause: the resume reads the file once, shows
//   the other's set and keeps its answer in the file, and asks nothing;
// - an answer with the same set: the new instant is written, without an update or a frame;
// - an empty, truncated or random file, a broken section header, a read-only file, a read-only folder and a missing
//   folder: one GET, the station is there, a valid record afterwards where writing is possible, one warning of Qt's
//   for the broken header and none otherwise;
// - a folder with a space, "#" and "%" in its name: written and read back;
// - two WallpaperViews with one file: one GET, or none with a record of an hour ago; both show the station;
// - a WallpaperView without issStoreFile: no store, one GET, and nothing in the state directory;
// - every request for the orbit went to the loopback server.
import QtCore
import QtQuick
import QtTest
import "../../build/package/contents/ui" as Package
import "../../build/package/contents/ui/issorbit.mjs" as OrbitAgent
import "../../build/package/contents/ui/sgp4.mjs" as Sgp4
import "../../build/clouds/server.mjs" as Server

Item {
    id: root

    width: 192
    height: 108

    TestCase {
        id: testCase

        name: "IssStore"
        when: windowShown

        readonly property real hour: 60 * 60 * 1000
        readonly property real day: 24 * hour
        // The start of a 12-hour window, the offset within each window, the start of most cases and the next request
        // after a success then.
        readonly property real t0: Date.UTC(2026, 11, 23, 0, 0, 0)
        readonly property real offset: 1 * hour
        readonly property real start: Date.UTC(2026, 11, 23, 9, 46, 0)
        readonly property real nextDue: t0 + 12 * hour + offset
        readonly property string orbitPath: "/NORAD/elements/gp.php?CATNR=25544&FORMAT=CSV"
        // An answer in CelesTrak's format with the element set of 2026-12-22T13:02:23.767Z
        // (tests/node/fixtures/iss-reference.mjs, source celestrak-1.raw), and the same numbers in a record.
        readonly property string answer: "OBJECT_NAME,OBJECT_ID,EPOCH,MEAN_MOTION,ECCENTRICITY,INCLINATION,RA_OF_ASC_NODE,"
            + "ARG_OF_PERICENTER,MEAN_ANOMALY,EPHEMERIS_TYPE,CLASSIFICATION_TYPE,NORAD_CAT_ID,ELEMENT_SET_NO,REV_AT_EPOCH,"
            + "BSTAR,MEAN_MOTION_DOT,MEAN_MOTION_DDOT\r\nISS (ZARYA),1998-067A,2026-12-22T13:02:23.767296,15.49957443,"
            + ".000676,51.6323,87.8343,155.6488,204.4821,0,U,25544,999,60100,.12407E-3,.6E-4,0\r\n"
        readonly property real servedEpochMs: 1797944543767.296
        // An epoch the evening before.
        readonly property real olderEpochMs: Date.UTC(2026, 11, 21, 20, 0, 0)

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        // The package's store with its calls counted.
        Component {
            id: countingStore

            QtObject {
                id: counting

                property url file
                property int loads: 0
                property int saves: 0
                readonly property Package.IssStore store: Package.IssStore {
                    file: counting.file
                }

                function load(): string {
                    counting.loads += 1;
                    return counting.store.load();
                }

                function save(text: string) {
                    counting.saves += 1;
                    counting.store.save(text);
                }
            }
        }

        function init() {
            failOnWarning(/./);
        }

        // --- The server ---------------------------------------------------------------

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

        function control(prefix, behaviour) {
            http("POST", "/_control/" + prefix, behaviour);
        }

        // Sends the answers the server has held for the prefix, and holds none from then on.
        function release(prefix) {
            control(prefix, { hold: false });
        }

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

        // --- The files ------------------------------------------------------------------

        // The URL of a file below build/clouds/iss-store/, given by its path there.
        function fileUrl(path) {
            return Qt.resolvedUrl("../../build/clouds/iss-store/") + path.split("/").map(encodeURIComponent).join("/");
        }

        // The file's bytes as text; "" for a missing file too (tools/clouds-test.sh allows XMLHttpRequest to read files).
        function bytes(path) {
            const xhr = new XMLHttpRequest();
            xhr.open("GET", fileUrl(path), false);
            xhr.send();
            return xhr.responseText;
        }

        // Whether a file exists there. StandardPaths looks below the scratch state directory (build/scratch/clouds/state).
        function exists(path) {
            return StandardPaths.locate(StandardPaths.GenericStateLocation, "../../../clouds/iss-store/" + path).toString() !== "";
        }

        // The record in the file's one key, read from its bytes; null when the file is not of that form.
        function recordText(path) {
            const m = /^\[General\]\nrecord=("\{.*\}")\n$/.exec(bytes(path));
            return m === null ? null : JSON.parse(m[1]);
        }

        // The text of a record with the served numbers and the given epoch, and with a first refusal when its instant is
        // given.
        function recordOf(prefix, okMs, epochMs, refusedMs) {
            return "{\"v\":1,\"url\":\"" + orbitUrl(prefix) + "\",\"ok\":" + okMs + ",\"refusals\":"
                + (refusedMs === undefined ? "0,\"refused\":null" : "1,\"refused\":" + refusedMs) + ",\"elements\":"
                + "{\"catalog\":25544,\"epochMs\":" + epochMs + ",\"bstar\":0.00012407,\"incl\":51.6323,\"raan\":87.8343,"
                + "\"ecc\":0.000676,\"argp\":155.6488,\"ma\":204.4821,\"n\":15.49957443}}";
        }

        // Writes a record as an earlier process would have left it; returns the file's bytes.
        function writeRecord(path, text) {
            const settings = createTemporaryQmlObject("import QtCore; Settings {}", testCase, "writer");
            settings.location = fileUrl(path);
            settings.setValue("record", text);
            settings.sync();
            compare(recordText(path), text, "the prepared file");
            return bytes(path);
        }

        // Writes a record as another process does while a view runs; returns the file's bytes. Not through a Settings
        // object: those of one process share what Qt holds of a file, and the view's would know the text without
        // reading it (tools/clouds-test.sh allows XMLHttpRequest to write files).
        function writeAsAnotherProcess(path, text) {
            const r = { done: false };
            const xhr = new XMLHttpRequest();
            xhr.onreadystatechange = function () {
                if (xhr.readyState === XMLHttpRequest.DONE)
                    r.done = true;
            };
            // Not synchronous: such a request ends before the event loop has written the bytes.
            xhr.open("PUT", fileUrl(path));
            xhr.send("[General]\nrecord=" + JSON.stringify(text) + "\n");
            tryVerify(() => r.done, 5000, "the write ends");
            compare(recordText(path), text, "the other process's record");
            return bytes(path);
        }

        function verifyRecord(path, prefix, okMs, epochMs) {
            compare(recordText(path), recordOf(prefix, okMs, epochMs), "the record in the file");
        }

        function makeStore(path) {
            return createTemporaryObject(countingStore, testCase, { file: fileUrl(path) });
        }

        // --- The views -------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/clouds/fixtures/" + name).toString();
        }

        // An EarthView showing the Earth (the clouds' fixture maps) with the station on, its orbit from the prefix's
        // URL and its clock standing still at the start.
        function createEarth(prefix, store, props) {
            control(prefix, { issText: answer });
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const view = createTemporaryObject(component, root, Object.assign({
                width: root.width,
                height: root.height,
                motion: "fixed",
                timeScale: 0,
                clockStart: start,
                cloudMode: "off",
                nightSky: false,
                solarEclipse: false,
                sunLiveImage: false,
                auroras: false,
                dayMap: fixture("grey.png"),
                nightMap: fixture("night-black.png"),
                normalSpecularMap: fixture("flat.png"),
                iss: true,
                issUrl: orbitUrl(prefix),
                issStore: store,
                issCheckOffsetMs: offset
            }, props || {}));
            verify(view, "EarthView could not be instantiated");
            return { view: view, scheduler: findChild(view, "redrawScheduler"), window: view.Window.window };
        }

        function config(entries) {
            return Object.assign({ Clouds: "off", SunLiveImage: false, NightSky: false, Auroras: false, PlaceChosen: true,
                PlaceName: "Prague Castle", PlaceLatitude: 50.09, PlaceLongitude: 14.40 }, entries);
        }

        // A hidden, so paused, WallpaperView with the prefix's orbit URL and the file ("" for none), its clock set
        // before the entries are: until then the station is off.
        function createWallpaper(prefix, path, entries) {
            control(prefix, { issText: answer });
            const holder = createTemporaryQmlObject("import QtQuick; Item { visible: false; width: 192; height: 108 }", root,
                "holder");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/WallpaperView.qml"));
            compare(component.status, Component.Ready, "WallpaperView.qml failed to load: " + component.errorString());
            const wallpaper = createTemporaryObject(component, holder, Object.assign({ width: 192, height: 108,
                configuration: config({ Iss: false }), issUrl: orbitUrl(prefix) }, path !== "" ? { issStoreFile: fileUrl(path) } : {}));
            verify(wallpaper, "WallpaperView could not be instantiated");
            const view = findChild(wallpaper, "earthView");
            verify(view, "EarthView 'earthView' not found");
            verify(view.paused, "paused while hidden");
            view.timeScale = 0;
            view.clockStart = start;
            view.issCheckOffsetMs = offset;
            wallpaper.configuration = config(entries);
            return { holder: holder, wallpaper: wallpaper, view: view };
        }

        function show(r) {
            r.holder.visible = true;
            tryVerify(() => !r.view.paused, 5000, "the view runs once shown");
        }

        function drawn(r, name) {
            const item = findChild(r.view, name);
            return item !== null && item.visible;
        }

        function verifyStation(r) {
            tryVerify(() => drawn(r, "issMarker"), 30000, "the marker is shown");
            verify(drawn(r, "issPath"), "its path is shown");
        }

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

        // --- Starts with and without a record -------------------------------------------------------

        function test_noFile() {
            const p = "store-first", file = "first.ini";
            const r = createWallpaper(p, file, { Iss: true });
            wait(500);
            verify(!exists(file), "nothing is written while hidden");
            show(r);
            verifyStation(r);
            expectRequests(p, 1, "the first start");
            verifyRecord(file, p, start, servedEpochMs);
        }

        function test_anHourAgo() {
            const p = "store-hour", file = "hour.ini";
            const before = writeRecord(file, recordOf(p, start - hour, olderEpochMs));
            const r = createWallpaper(p, file, { Iss: true });
            show(r);
            verifyStation(r);
            compare(r.view.issElements.epochMs, olderEpochMs, "the stored set");
            expectRequests(p, 0, "an hour after the last answer");
            compare(bytes(file), before, "the file is unchanged");
        }

        // The stored orbit is there before the view needs it: no frame shows the fallback orbit.
        function test_anHourAgoInIssView() {
            const p = "store-chase", file = "chase.ini";
            const before = writeRecord(file, recordOf(p, start - hour, olderEpochMs));
            const r = createWallpaper(p, file, { Iss: false, View: "issChase" });
            const live = [];
            const onSwap = () => {
                if (r.view.shownIssView === "issChase" && r.view.ready)
                    live.push(r.view.issLive);
            };
            const window = root.Window.window;
            window.frameSwapped.connect(onSwap);
            show(r);
            tryVerify(() => r.view.shownIssView === "issChase" && r.view.ready, 30000, "ISS Chase is shown");
            drainFrames(window);
            wait(500);
            window.frameSwapped.disconnect(onSwap);
            verify(live.length > 0, "frames were seen");
            verify(live.every(l => l), "the live orbit in every frame: " + live);
            expectRequests(p, 0, "an hour after the last answer");
            compare(bytes(file), before, "the file is unchanged");
        }

        function test_aDayAgo() {
            const p = "store-day", file = "day.ini";
            const before = writeRecord(file, recordOf(p, start - 25 * hour, olderEpochMs));
            control(p, { hold: true });
            const r = createEarth(p, makeStore(file));
            tryVerify(() => r.view.issElements !== null, 10000, "the stored set is committed");
            compare(r.view.issElements.epochMs, olderEpochMs);
            expectRequests(p, 1, "the request that is due");
            verify(OrbitAgent.sharedAgent.inFlight() !== null, "not answered yet");
            compare(r.view.issElements.epochMs, olderEpochMs);
            compare(bytes(file), before, "the file is unchanged before the answer");
            release(p);
            tryVerify(() => r.view.issElements.epochMs === servedEpochMs, 10000, "the new set is committed");
            verifyRecord(file, p, start, servedEpochMs);
            expectRequests(p, 1, "one request");
        }

        // --- The station not wanted -----------------------------------------------------------------

        function test_notWanted_data() {
            return [
                { tag: "iss off", name: "off", away: { iss: false }, back: { iss: true } },
                { tag: "mars", name: "mars", away: { body: "mars" }, back: { body: "earth" } }
            ];
        }

        function test_notWanted(data) {
            const p = "store-none-" + data.name;
            const store = makeStore("none-" + data.name + ".ini");
            const r = createEarth(p, store, data.away);
            tryVerify(() => r.view.ready, 30000, "the globe is shown");
            for (let k = 1; k <= 3; ++k) {
                r.view.clockStart = nextDue + k * 12 * hour;
                wait(150);
            }
            r.view.clockStart = start;
            compare(store.loads, 0, "nothing is read");
            compare(store.saves, 0, "nothing is written");
            Object.assign(r.view, data.back);
            tryVerify(() => r.view.issElements !== null, 10000, "the station is wanted");
            verify(store.loads > 0, "read");
            compare(store.saves, 1, "written");
        }

        function test_notWantedLeavesTheFile_data() {
            const rows = [];
            for (const [name, away] of [["off", { Iss: false }], ["mars", { Iss: true, Body: "mars" }]]) {
                for (const stored of [false, true])
                    rows.push({ tag: name + (stored ? ", a record" : ", no file"), name: name, away: away, stored: stored });
            }
            return rows;
        }

        function test_notWantedLeavesTheFile(data) {
            const p = "store-wp-" + data.name + (data.stored ? "-stored" : ""), file = p + ".ini";
            const before = data.stored ? writeRecord(file, recordOf(p, start - hour, olderEpochMs)) : "";
            const r = createWallpaper(p, file, data.away);
            show(r);
            tryVerify(() => r.view.ready, 30000, "the body is shown");
            wait(500);
            expectRequests(p, 0, "no request");
            compare(exists(file), data.stored, "whether the file exists");
            compare(bytes(file), before, "the file's bytes");
            r.wallpaper.configuration = config({ Iss: true });
            verifyStation(r);
            if (data.stored) {
                compare(r.view.issElements.epochMs, olderEpochMs, "read from the file");
                expectRequests(p, 0, "an hour after the last answer");
            } else {
                expectRequests(p, 1, "without a record");
                verifyRecord(file, p, start, servedEpochMs);
            }
        }

        // --- Pause ----------------------------------------------------------------------------------

        function test_pausedDuringTheRequest() {
            const p = "store-flight", file = "flight.ini", store = makeStore(file);
            control(p, { hold: true });
            const r = createEarth(p, store);
            expectRequests(p, 1, "held by the server");
            r.view.pauseRequested = true;
            verify(r.view.paused);
            release(p);
            wait(1000);
            compare(store.saves, 0, "nothing is written while paused");
            verify(!exists(file), "no file");
            r.view.pauseRequested = false;
            tryCompare(store, "saves", 1, 10000);
            expectRequests(p, 2, "asked again after the resume");
            verifyRecord(file, p, start, servedEpochMs);
        }

        function test_pausedAfterTheAnswer() {
            const p = "store-pause", file = "pause.ini", store = makeStore(file);
            const r = createEarth(p, store);
            store.savesChanged.connect(() => {
                if (store.saves === 1)
                    Qt.callLater(() => { r.view.pauseRequested = true; });
            });
            tryVerify(() => r.view.paused, 10000, "paused right after the answer");
            compare(store.saves, 1, "written with the answer, before the pause");
            const loads = store.loads;
            const before = bytes(file);
            verifyRecord(file, p, start, servedEpochMs);
            for (let k = 0; k < 6; ++k) {
                r.view.clockStart = nextDue + k * 12 * hour;
                wait(150);
            }
            const back = start - 3 * day;
            r.view.clockStart = back;
            wait(1000);
            compare(store.loads, loads, "nothing is read while paused");
            compare(store.saves, 1, "nothing is written while paused");
            compare(bytes(file), before, "the file is unchanged");
            r.view.pauseRequested = false;
            tryCompare(store, "saves", 2, 10000);
            verifyRecord(file, p, back, servedEpochMs);
            wait(500);
            compare(store.saves, 2, "written once");
            compare(store.loads, loads + 1, "after one look");
            expectRequests(p, 1, "a corrected instant asks nothing");
        }

        function test_answerOfAnotherProcess_data() {
            return [{ tag: "a success", name: "success", refused: false }, { tag: "a first refusal", name: "refusal", refused: true }];
        }

        // The clock is moved back during the pause, and another process is answered an hour before the clock's new time:
        // later than anything this process knows, though its own success counts as from the new time.
        function test_answerOfAnotherProcess(data) {
            const p = "store-other-" + data.name, file = p + ".ini", store = makeStore(file);
            const r = createEarth(p, store);
            tryVerify(() => r.view.issElements !== null, 10000, "the elements are committed");
            verifyRecord(file, p, start, servedEpochMs);
            r.view.pauseRequested = true;
            verify(r.view.paused);
            const loads = store.loads, back = start - 3 * day, at = back - hour, newerEpochMs = servedEpochMs + 6 * hour;
            r.view.clockStart = back;
            const written = data.refused ? recordOf(p, at - hour, newerEpochMs, at) : recordOf(p, at, newerEpochMs);
            const before = writeAsAnotherProcess(file, written);
            wait(500);
            compare(store.loads, loads, "nothing is read while paused");
            compare(store.saves, 1, "nothing is written while paused");
            compare(bytes(file), before, "the file is unchanged");
            compare(r.view.issElements.epochMs, servedEpochMs, "nothing is shown while paused");
            r.view.pauseRequested = false;
            tryVerify(() => r.view.issElements.epochMs === newerEpochMs, 10000, "the other process's set is committed");
            wait(500);
            compare(store.loads, loads + 1, "one look");
            if (data.refused) {
                // The own success, as late as the refusal at most, is later than the one in the file.
                compare(store.saves, 2, "written once");
                compare(recordText(file), recordOf(p, at, newerEpochMs, at), "the refusal and its count stay");
            } else {
                compare(store.saves, 1, "nothing to write");
                compare(bytes(file), before, "the file's bytes");
            }
            const state = OrbitAgent.sharedAgent.state(orbitUrl(p));
            compare(state.refusals, data.refused ? 1 : 0);
            compare(state.retryAt, data.refused ? at + day : NaN);
            expectRequests(p, 1, "no further request");
        }

        // --- Cost -----------------------------------------------------------------------------------

        // The answer is held until the clock change's own update has been drained before the window.
        function test_sameSetCostsNoFrame() {
            const p = "store-same", file = "same.ini", store = makeStore(file);
            const r = createEarth(p, store);
            tryVerify(() => r.view.issElements !== null, 10000, "the elements are committed");
            tryVerify(() => r.view.ready, 30000, "the globe is drawn");
            compare(store.saves, 1);
            control(p, { hold: true });
            frameSpy.target = r.window;
            r.view.clockStart = nextDue;
            drainFrames(r.window);
            const updates = r.scheduler.updateCount;
            frameSpy.clear();
            verify(OrbitAgent.sharedAgent.inFlight() !== null, "not answered yet");
            release(p);
            tryCompare(store, "saves", 2, 10000);
            wait(500);
            expectRequests(p, 2, "one check");
            compare(store.saves, 2, "one write");
            compare(r.scheduler.updateCount, updates, "updates");
            compare(frameSpy.count, 0, "frames");
            verifyRecord(file, p, nextDue, servedEpochMs);
        }

        // --- Files that cannot be read or written ----------------------------------------------------

        function test_damaged_data() {
            return [
                { tag: "empty", file: "empty.ini", writable: true },
                { tag: "truncated", file: "truncated.ini", writable: true },
                { tag: "random", file: "random.ini", writable: true },
                { tag: "broken header", file: "broken-header.ini", writable: true, warning: true },
                { tag: "read-only file", file: "read-only.ini", writable: false },
                { tag: "read-only folder", file: "read-only/iss.ini", writable: false },
                { tag: "missing folder", file: "missing/deeper/iss.ini", writable: true }
            ];
        }

        // What Qt keeps of a damaged file's other content stays in it, so the record is read by its key here.
        function test_damaged(data) {
            const p = "store-bad-" + data.tag.replace(" ", "-");
            const existed = exists(data.file), before = bytes(data.file);
            if (data.warning)
                ignoreWarning(/QML Settings: Failed to initialize QSettings instance/);
            const store = makeStore(data.file);
            const r = createEarth(p, store);
            tryVerify(() => r.view.issElements !== null, 10000, "the station is there");
            compare(r.view.issElements.epochMs, servedEpochMs);
            expectRequests(p, 1, data.tag);
            compare(store.saves, 1);
            if (data.writable) {
                const m = /^record=(".*")$/m.exec(bytes(data.file));
                verify(m !== null, "the file has the key: " + bytes(data.file));
                compare(JSON.parse(m[1]), recordOf(p, start, servedEpochMs));
                const state = OrbitAgent.stateOfRecord(JSON.parse(m[1]), orbitUrl(p));
                verify(state !== null, "a valid record");
                compare(state.lastSuccessMs, start);
            } else {
                compare(exists(data.file), existed, "whether the file exists");
                compare(bytes(data.file), before, "the old bytes");
            }
        }

        function test_folderName() {
            const p = "store-name", file = "a #1 100% b?/iss.ini";
            verify(!exists(file));
            const r = createWallpaper(p, file, { Iss: true });
            show(r);
            verifyStation(r);
            verify(exists(file), "in the folder of that name");
            verifyRecord(file, p, start, servedEpochMs);
            const again = "store-name-again";
            const before = writeRecord(file, recordOf(again, start - hour, olderEpochMs));
            const store = makeStore(file);
            const e = createEarth(again, store);
            tryVerify(() => e.view.issElements !== null, 10000, "read back");
            compare(e.view.issElements.epochMs, olderEpochMs);
            expectRequests(again, 0, "an hour after the last answer");
            compare(bytes(file), before);
        }

        // --- Several wallpapers, and none ------------------------------------------------------------

        function test_twoWallpapers_data() {
            return [
                { tag: "no file", name: "store-two", stored: false, requests: 1, epochMs: servedEpochMs },
                { tag: "an hour ago", name: "store-two-hour", stored: true, requests: 0, epochMs: olderEpochMs }
            ];
        }

        function test_twoWallpapers(data) {
            const p = data.name, file = p + ".ini";
            if (data.stored)
                writeRecord(file, recordOf(p, start - hour, olderEpochMs));
            const a = createWallpaper(p, file, { Iss: true });
            const b = createWallpaper(p, file, { Iss: true });
            show(a);
            show(b);
            verifyStation(a);
            verifyStation(b);
            compare(a.view.issElements.epochMs, data.epochMs);
            verify(a.view.issElements === b.view.issElements, "the same set");
            expectRequests(p, data.requests, data.tag);
            verifyRecord(file, p, data.stored ? start - hour : start, data.epochMs);
        }

        function test_noStoreFile() {
            const p = "store-without";
            const r = createWallpaper(p, "", { Iss: true });
            compare(r.view.issStore, null, "no store");
            show(r);
            verifyStation(r);
            expectRequests(p, 1, "one request");
            compare(StandardPaths.locate(StandardPaths.GenericStateLocation, "io.github.m5x.earthlive",
                StandardPaths.LocateDirectory).toString(), "", "nothing in the state directory");
        }

        // Every request for the orbit went to the loopback server.
        function cleanupTestCase() {
            const log = OrbitAgent.sharedAgent.requestLog;
            verify(log.length > 0, "the agent made no request");
            for (const e of log)
                verify(e.url.indexOf(Server.BASE + "/") === 0, "a request left the loopback server: " + JSON.stringify(e));
        }
    }
}
