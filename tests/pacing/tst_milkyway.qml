// SPDX-License-Identifier: MIT
// Headless tests of when the night sky's Milky Way map is loaded and what its load costs in
// scheduler updates and frames (the assembled EarthView, build/package, see tools/build.sh), under
// Mesa llvmpipe on Xvfb (tools/pacing-test.sh, which also writes the fixtures in
// build/pacing/fixtures/). Every view has clouds off, motion "fixed" and a frozen clock
// (timeScale 0), so it updates only when asked; a clockStart change costs one update. The camera
// stands over the sub-solar point of the March equinox instant `day` (dark 0); `night`, 12 hours
// later, puts it in deep night (deep 1). Updates are read from the scheduler's updateCount, frames
// from a SignalSpy on the window's frameSwapped, each after the view has settled.
// - the day side: no load and no extra update;
// - the first dark update requests the map, and its readiness costs exactly one update;
// - the map is kept through day and night: no reload;
// - with the night sky off nothing is loaded; switching it off releases the map, switching it on
//   again requests it at the next dark update;
// - a map that becomes ready while the view is paused draws nothing until the update on resume
//   (counted from a drain after the pause);
// - a map that fails to load (missing, truncated): one warning, no update, no retry.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/astronomy.mjs" as Astronomy
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/sky.mjs" as Sky
import "../../build/package/contents/ui/clouds.mjs" as Clouds

Item {
    id: root

    width: 192
    height: 108

    TestCase {
        id: testCase

        name: "MilkyWayLoading"
        when: windowShown

        readonly property real day: Date.parse("2024-03-20T12:00:00Z")
        readonly property real dayLater: Date.parse("2024-03-20T13:00:00Z")
        readonly property real night: Date.parse("2024-03-21T00:00:00Z")
        readonly property var subsolar: Astronomy.subsolarOfDate(day)
        readonly property var warning: /^MilkyWay: the Milky Way map failed to load/

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        SignalSpy {
            id: statusSpy
            signalName: "statusChanged"
        }

        // --- Helpers ------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/pacing/fixtures/" + name).toString();
        }

        // Creates a Whole Earth view over the sub-solar point of `day` at the instant t with the given
        // properties, waits until it is shown and settled and returns { view, scheduler }.
        function create(t, props) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const view = createTemporaryObject(component, root, Object.assign({ width: root.width, height: root.height,
                view: "wholeEarth", lat: subsolar.lat, lon: subsolar.lon, cloudMode: "off", motion: "fixed", timeScale: 0,
                clockStart: t, nightSky: true, dayMap: fixture("grey.png"), nightMap: fixture("night-black.png"),
                normalSpecularMap: fixture("flat.png") }, props));
            verify(view, "EarthView could not be instantiated");
            const scheduler = findChild(view, "redrawScheduler");
            verify(scheduler, "RedrawScheduler 'redrawScheduler' not found");
            const r = { view: view, scheduler: scheduler };
            waitShown(r);
            return r;
        }

        // Waits until the view shows the globe (and, with the night sky on, the stars and a settled
        // Milky Way map), has swapped every frame requested so far (drainFrames: the first one compiles
        // the globe's shader, which can take many seconds on a loaded host) and has settled.
        function waitShown(r) {
            frameSpy.target = r.view.Window.window;
            verify(frameSpy.valid, "the window does not expose frameSwapped");
            tryVerify(() => r.view.ready, 30000, "the view did not become ready");
            if (r.view.nightSky) {
                tryVerify(() => sky(r) !== null && sky(r).ready, 30000, "the night sky did not become ready");
                waitMilkyWay(r);
            }
            const effect = findChild(r.view, "earthEffect");
            verify(effect.status !== ShaderEffect.Error, "shader error: " + effect.log);
            drainFrames(r.view.Window.window);
            settle(200);
        }

        function sky(r) {
            return findChild(r.view, "nightSky");
        }

        function image(r) {
            return findChild(r.view, "milkyWayImage");
        }

        function milkyWay(r) {
            return findChild(r.view, "milkyWay");
        }

        function effect(r) {
            return findChild(r.view, "milkyWayEffect");
        }

        // Waits until the Milky Way map is not loading and, once loaded, shown by an update.
        function waitMilkyWay(r) {
            tryVerify(() => image(r).status !== Image.Loading && (image(r).status !== Image.Ready || milkyWay(r).shown), 30000,
                "the Milky Way map did not settle");
        }

        // Waits until no frame has been swapped for quietMs.
        function settle(quietMs) {
            for (let i = 0; i < 50; ++i) {
                frameSpy.clear();
                wait(quietMs);
                if (frameSpy.count === 0)
                    return;
            }
            fail("frames kept arriving");
        }

        // Asks the window for a frame and waits until a frame synchronised after the request has
        // been swapped, so no frame of an earlier update is still in flight.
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

        // Sets the clock to t and waits until the view shows it, its Milky Way map has settled and no
        // frame follows; returns the updates it cost.
        function setClock(r, t) {
            const before = r.scheduler.updateCount;
            r.view.clockStart = t;
            tryVerify(() => r.scheduler.timeMs === t, 5000, "the view did not show the instant");
            if (sky(r))
                waitMilkyWay(r);
            wait(300);
            settle(200);
            return r.scheduler.updateCount - before;
        }

        function initTestCase() {
            const camera = Camera.cameraBasis(Object.assign({ lat: subsolar.lat, lon: subsolar.lon }, Camera.VIEWS.wholeEarth)).position;
            const exposureAt = t => {
                const s = Astronomy.subsolarOfDate(t);
                return Sky.exposure(camera, Astronomy.latLonToVec(s.lat, s.lon));
            };
            compare(exposureAt(day).dark, 0, "day side at day");
            compare(exposureAt(dayLater).dark, 0, "day side an hour later");
            compare(exposureAt(night).deep, 1, "deep night at night");
        }

        // No view of this test made a live-cloud request.
        function cleanupTestCase() {
            compare(JSON.stringify(Clouds.sharedHub.requestLog), "[]", "live-cloud requests were made");
        }

        // --- The day side ------------------------------------------------------------------

        function test_daySide() {
            const r = create(day, {});
            const before = r.scheduler.updateCount;
            frameSpy.clear();
            wait(3000);
            compare(r.scheduler.updateCount, before, "updates on the day side");
            compare(frameSpy.count, 0, "frames on the day side");
            compare(image(r).source.toString(), "", "the map is not requested on the day side");
            compare(image(r).status, Image.Null, "the map is not loaded on the day side");
            compare(setClock(r, dayLater), 1, "a clock change on the day side costs one update");
            compare(image(r).source.toString(), "", "the map is still not requested");
            compare(image(r).status, Image.Null);
            verify(!effect(r).visible, "the Milky Way is not drawn");
        }

        // --- The first dark update, then day and night again -----------------------------

        function test_firstDarkThenKept() {
            const r = create(day, {});
            const before = r.scheduler.updateCount;
            // Frames are counted from the moment the map is ready.
            const countFromReady = () => {
                if (image(r).status === Image.Ready)
                    frameSpy.clear();
            };
            image(r).statusChanged.connect(countFromReady);
            // The frame that serves the map's update (the second): a swap after a synchronisation
            // delivered after that update. The window's signals come from the render thread through
            // queued connections, so a synchronisation made before the update can be delivered after
            // it; the update therefore arms the check with a queued call, which is delivered after
            // every signal queued before it. The first frame drawing the map can take longer than any
            // fixed wait on a loaded host, and the frame of the clock change's update, requested
            // before the map was ready, can swap after it and is no evidence of the map's frame.
            const window = r.view.Window.window;
            let armed = false, synced = false, swapped = false;
            const arm = () => { armed = true; };
            const onUpdate = () => { if (r.scheduler.updateCount === before + 2) Qt.callLater(arm); };
            const onSync = () => { if (armed) synced = true; };
            const onSwap = () => { if (synced) swapped = true; };
            r.scheduler.updateCountChanged.connect(onUpdate);
            window.afterSynchronizing.connect(onSync);
            window.frameSwapped.connect(onSwap);
            r.view.clockStart = night;
            tryVerify(() => r.scheduler.timeMs === night, 5000, "the view did not show the night");
            verify(milkyWay(r).requested, "the map is requested in the first dark update");
            tryVerify(() => image(r).status === Image.Ready, 30000, "the map did not load");
            waitMilkyWay(r);
            tryVerify(() => swapped, 30000, "the frame of the map's update was not swapped");
            r.scheduler.updateCountChanged.disconnect(onUpdate);
            window.afterSynchronizing.disconnect(onSync);
            window.frameSwapped.disconnect(onSwap);
            image(r).statusChanged.disconnect(countFromReady);
            verify(frameSpy.count >= 1, "a frame rendered after the map is ready");
            settle(200);
            compare(r.scheduler.updateCount, before + 2, "one update for the clock change and one when the map is ready");
            verify(effect(r).visible, "the Milky Way is drawn");

            // Day and night again: only the clock changes cost updates, and the map stays.
            const source = image(r).source.toString();
            statusSpy.target = image(r);
            statusSpy.clear();
            compare(setClock(r, day), 1, "back to the day side");
            verify(!effect(r).visible, "the Milky Way is not drawn by day");
            compare(setClock(r, night), 1, "night again");
            compare(statusSpy.count, 0, "the map's status did not change");
            compare(image(r).source.toString(), source, "the map's source did not change");
            compare(image(r).status, Image.Ready);
            verify(effect(r).visible, "the Milky Way is drawn again");
        }

        // --- The night sky off --------------------------------------------------------------

        function test_nightSkyOff() {
            const r = create(night, { nightSky: false });
            compare(sky(r), null, "no night-sky item with the night sky off");
            compare(image(r), null, "no Milky Way map with the night sky off");
            compare(setClock(r, Date.parse("2024-03-21T01:00:00Z")), 1, "a clock change costs one update");
            compare(image(r), null, "still no Milky Way map");
        }

        function test_switchOffReleasesThenOnRequestsAgain() {
            const r = create(night, {});
            compare(image(r).status, Image.Ready, "the map is loaded in deep night");

            // Off: the night-sky item and its map are released at the next update.
            const before = r.scheduler.updateCount;
            r.view.nightSky = false;
            tryVerify(() => sky(r) === null, 5000, "the night-sky item was not released");
            settle(200);
            compare(r.scheduler.updateCount, before + 1, "one update for the switch");
            compare(image(r), null, "the Milky Way map is released");

            // On again on the day side: nothing of the Milky Way is requested. (Switched on in deep
            // night, the star table and the map would both become ready after the same switch, and
            // their two update requests may be served by one update.)
            compare(setClock(r, day), 1, "to the day side");
            r.view.nightSky = true;
            tryVerify(() => sky(r) !== null && sky(r).ready, 30000, "the night sky did not become ready");
            settle(200);
            compare(image(r).source.toString(), "", "the map is not requested on the day side");
            compare(image(r).status, Image.Null);

            // The next dark update requests the map again; its readiness costs one update.
            compare(setClock(r, night), 2, "one update for the clock change and one when the map is ready");
            compare(image(r).status, Image.Ready, "the map is loaded again");
            verify(effect(r).visible, "the Milky Way is drawn");
        }

        // --- Paused while the map loads ------------------------------------------------------

        function test_pausedDuringLoad() {
            // A map no other view loads, so it is not in Qt's pixmap cache and loads asynchronously.
            const r = create(day, { milkyWayMap: fixture("milkyway-pause.ktx") });
            let statusAtPause = -1;
            const pauseOnRequest = () => {
                if (image(r).source.toString() === "")
                    return;
                Qt.callLater(() => {
                    statusAtPause = image(r).status;
                    r.view.pauseRequested = true;
                });
            };
            image(r).sourceChanged.connect(pauseOnRequest);
            r.view.clockStart = night;
            tryVerify(() => r.view.paused, 5000, "the view did not pause");
            image(r).sourceChanged.disconnect(pauseOnRequest);
            compare(statusAtPause, Image.Loading, "paused while the map loads");
            const updates = r.scheduler.updateCount;
            // Three frames may still come, each longer than any fixed wait on a loaded host: that of the clock
            // change's update, the one a pause draws of its own, and the one Qt Quick draws when the hidden Image
            // has its map (docs/pacing.md "Pause"). The paused window starts after two drains that follow the
            // map's arrival; the second is requested at least 50 ms (tryVerify's step) after the pause.
            frameSpy.clear();
            const drainStart = Date.now();
            tryVerify(() => image(r).status === Image.Ready, 30000, "the map did not load");
            drainFrames(r.view.Window.window);
            drainFrames(r.view.Window.window);
            console.log("milkyway: paused during the load: drained " + frameSpy.count + " frames in "
                + (Date.now() - drainStart) + " ms");
            frameSpy.clear();
            wait(1000);
            compare(frameSpy.count, 0, "frames while paused");
            compare(r.scheduler.updateCount, updates, "updates while paused");
            verify(!effect(r).visible, "the Milky Way is not drawn before an update");

            r.view.pauseRequested = false;
            verify(!r.view.paused);
            compare(r.scheduler.updateCount, updates + 1, "one update on resume");
            verify(effect(r).visible, "the Milky Way is drawn after the update");
            wait(1000);
            verify(frameSpy.count >= 1, "a frame rendered on resume");
            compare(r.scheduler.updateCount, updates + 1);
        }

        // --- A map that fails to load ----------------------------------------------------

        function test_loadError_data() {
            return [
                { tag: "missing", map: "milkyway-missing.ktx" },
                { tag: "truncated", map: "milkyway-truncated.ktx" }
            ];
        }

        function test_loadError(data) {
            // ignoreWarning consumes the first matching warning; failOnWarning fails the test on any further one.
            ignoreWarning(warning);
            failOnWarning(warning);
            const r = create(day, { milkyWayMap: fixture(data.map) });
            compare(setClock(r, night), 1, "one update for the clock change, none for the error");
            compare(image(r).status, Image.Error, "the map ends in an error");
            verify(!effect(r).visible, "the Milky Way is not drawn");
            verify(sky(r).ready, "the stars are drawn");

            statusSpy.target = image(r);
            statusSpy.clear();
            compare(setClock(r, day), 1, "back to the day side");
            compare(setClock(r, night), 1, "night again");
            compare(statusSpy.count, 0, "the map is not loaded again");
            compare(image(r).status, Image.Error);
        }
    }
}
