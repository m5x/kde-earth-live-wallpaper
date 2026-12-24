// SPDX-License-Identifier: MIT
// Headless tests of the Moon and the planets in the night sky (the assembled EarthView,
// build/package, see tools/build.sh) under Mesa llvmpipe on Xvfb (tools/pacing-test.sh, which
// also writes the fixture copies of the Moon map in build/pacing/fixtures/). The camera stands
// in Whole Earth over 0° N 0° E on 2026-01-06, by day: the Moon is in frame at 15:00 UTC
// (`moonTime`) and out of frame at 12:00 UTC (`noMoonTime`), at both orientations.
// Loading (clouds off, motion "fixed", frozen clock: a clockStart change costs one update):
// - the Moon out of frame: no map requested;
// - the Moon in frame: the map requested once, its readiness costs exactly one update, the Moon
//   drawn; the map kept when the Moon leaves the frame, and not loaded again;
// - a map that becomes ready while the view is paused draws nothing until the update on resume;
// - a missing map: one warning, no update, no Moon, no retry;
// - the night sky off: no object of the Moon and the planets, and switching it off releases them.
// The day term, with pixelWidth and pixelHeight simulating 3840×2160 and 2160×3840 and the time warp
// making the computed interval 100 ms; a rate is checked on 20 scheduler updates, however long they
// take (followUpdates, checkRate), and frames are counted with a SignalSpy on the window's frameSwapped:
// - the Moon in frame by day binds; without the Moon, today's (the globe's) rate;
// - dark views with the Moon in frame keep the sky's rate and do not evaluate the Moon's term;
// - zero frames and updates while paused with the Moon in frame by day, one update on resume;
// - the night sky off: the term is never evaluated and the interval is the globe's.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/pacing.mjs" as Pacing
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/sky.mjs" as Sky
import "../../build/package/contents/ui/skybodies.mjs" as SkyBodies
import "../../build/package/contents/ui/clouds.mjs" as Clouds

Item {
    id: root

    width: 192
    height: 108

    TestCase {
        id: testCase

        name: "SkyBodiesPacing"
        when: windowShown

        readonly property var place: ({ lat: 0, lon: 0 })
        readonly property real moonTime: Date.parse("2026-01-06T15:00:00Z")
        readonly property real noMoonTime: Date.parse("2026-01-06T12:00:00Z")
        // Dark with the Moon in frame: the Moon at the limb over 0° N 0° E.
        readonly property real darkMoonTime: Date.parse("2026-01-23T02:45:00Z")
        readonly property var landscape4k: ({ name: "3840x2160", w: 3840, h: 2160 })
        readonly property var portrait4k: ({ name: "2160x3840", w: 2160, h: 3840 })
        readonly property var warning: /^SkyBodies: the Moon map failed to load/
        // The rate cases: the time warp makes the interval targetInterval real ms, and they follow the
        // updates the rule makes in period real ms (also the length of the paused window). bandHigh: how
        // far the updates may exceed the rule's rate over the time that passed (checkRate).
        readonly property int period: 2000
        readonly property real targetInterval: 100
        readonly property real bandHigh: 0.1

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

        // Creates a Whole Earth view over the place with clouds off and the given properties, waits
        // until it is shown and settled and returns { view, scheduler }.
        function create(props) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const view = createTemporaryObject(component, root, Object.assign({ width: root.width, height: root.height,
                view: "wholeEarth", lat: place.lat, lon: place.lon, cloudMode: "off", motion: "fixed", timeScale: 0,
                nightSky: true, dayMap: fixture("grey.png"), nightMap: fixture("night-black.png"),
                normalSpecularMap: fixture("flat.png") }, props));
            verify(view, "EarthView could not be instantiated");
            const scheduler = findChild(view, "redrawScheduler");
            verify(scheduler, "RedrawScheduler 'redrawScheduler' not found");
            const r = { view: view, scheduler: scheduler };
            waitShown(r);
            return r;
        }

        // Waits until the view shows the globe (and, with the night sky on, the stars and settled
        // Milky Way and Moon maps) and has swapped every frame requested so far (drainFrames): the
        // first one compiles the globe's shader, which can take many seconds on a loaded host.
        function waitShown(r) {
            frameSpy.target = r.view.Window.window;
            verify(frameSpy.valid, "the window does not expose frameSwapped");
            tryVerify(() => r.view.ready, 30000, "the view did not become ready");
            if (r.view.nightSky) {
                tryVerify(() => sky(r) !== null && sky(r).ready, 30000, "the night sky did not become ready");
                const milkyWay = findChild(r.view, "milkyWay"), milkyWayImage = findChild(r.view, "milkyWayImage");
                tryVerify(() => milkyWayImage.status !== Image.Loading && (milkyWayImage.status !== Image.Ready || milkyWay.shown),
                    30000, "the Milky Way map did not settle");
                tryVerify(() => bodies(r).settled, 30000, "the Moon map did not settle");
            }
            const effect = findChild(r.view, "earthEffect");
            verify(effect.status !== ShaderEffect.Error, "shader error: " + effect.log);
            drainFrames(r.view.Window.window);
        }

        function sky(r) {
            return findChild(r.view, "nightSky");
        }

        function bodies(r) {
            return findChild(r.view, "skyBodies");
        }

        function image(r) {
            return findChild(r.view, "skyMoonImage");
        }

        function moonDisc(r) {
            return findChild(r.view, "skyMoon");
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

        // Sets the clock to t and waits until the view shows it, its Moon map has settled and no
        // frame follows; returns the updates it cost.
        function setClock(r, t) {
            const before = r.scheduler.updateCount;
            r.view.clockStart = t;
            tryVerify(() => r.scheduler.timeMs === t, 5000, "the view did not show the instant");
            if (sky(r))
                tryVerify(() => bodies(r).settled, 30000, "the Moon map did not settle");
            wait(300);
            settle(200);
            return r.scheduler.updateCount - before;
        }

        function countFrames(ms) {
            frameSpy.clear();
            wait(ms);
            return frameSpy.count;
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
            r.scheduler.frameRequested.connect(onUpdate);
            frameSpy.clear();
            const start = Date.now();
            tryVerify(() => records.length >= count, 30000, "the view did not make " + count + " updates");
            r.scheduler.frameRequested.disconnect(onUpdate);
            return { records: records, updates: r.scheduler.updateCount - updates, frames: frameSpy.count,
                elapsedMs: Date.now() - start };
        }

        // Checks a run of followUpdates against the rule: ruleAt(t) is the interval, real ms, of an update
        // that shows the instant t, within 1e-6 ms. Every update armed the timer with the rule's
        // interval at its own instant, whole ms rounded up and shortened by its lateness (by at most half),
        // requested one frame and has it, within 2: one may be in flight at each end of the run. No more
        // updates came than the rule allows in the time that passed. A late machine makes them fewer, never
        // more.
        function checkRate(run, label, ruleAt) {
            run.records.forEach((u, i) => {
                const at = label + ": update " + (i + 1) + ": ", rule = ruleAt(u.armedAt);
                verify(Math.abs(u.intervalMs - rule) < 1e-6, at + "interval " + u.intervalMs + ", rule " + rule);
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

        // The updates of a run per simulated minute, for the log.
        function runFpm(run, timeScale) {
            return (run.updates / (run.elapsedMs * timeScale / 60000)).toFixed(3);
        }

        // The scheduler's rule at the instant t for a fixed camera over the place in Whole Earth:
        // { dark, moon, interval, globe }, with the Moon's term (skybodies.mjs moonImageSpeed) only in a
        // view that is not dark, as RedrawScheduler.qml evaluates it.
        function rule(res, t, timeScale, nightSky) {
            const camera = Object.assign({}, place, Camera.VIEWS.wholeEarth);
            const dark = Sky.exposureAt(camera.lat, camera.lon, t).dark;
            const common = { motion: "fixed", speed: Pacing.DEFAULT_ORBIT_SPEED, pixelWidth: res.w, pixelHeight: res.h,
                maxFps: Pacing.DEFAULT_MAX_FPS, maxIntervalMs: Pacing.DEFAULT_MAX_INTERVAL_MS, timeScale: timeScale };
            const globe = Pacing.redrawIntervalMs(Object.assign({ zoom: camera.zoom, pitch: camera.pitch }, common));
            if (!nightSky)
                return { dark: dark, moon: null, interval: globe, globe: globe };
            let moon = null;
            if (!Pacing.skyEntersPacing(dark)) {
                const s = SkyBodies.moonImageSpeed({ camera: camera, timeMs: t, stepMs: Pacing.MOON_PACING.stepMs,
                    pixelWidth: res.w, pixelHeight: res.h });
                moon = { nightSky: true, inFrame: s.inFrame, visible: s.visible, pxPerSec: s.pxPerSec };
            }
            return {
                dark: dark,
                moon: moon,
                interval: Pacing.redrawIntervalWithSkyMs(Object.assign({ camera: camera, dark: dark, moon: moon }, common)),
                globe: globe
            };
        }

        function initTestCase() {
            console.log("GraphicsInfo: api " + GraphicsInfo.api + ", OpenGL " + GraphicsInfo.majorVersion + "."
                + GraphicsInfo.minorVersion + ", profile " + GraphicsInfo.profile);
            const camera = Object.assign({}, place, Camera.VIEWS.wholeEarth);
            for (const res of [{ w: root.width, h: root.height }, { w: root.height, h: root.width }, landscape4k, portrait4k]) {
                const inView = SkyBodies.moonImageSpeed({ camera: camera, timeMs: moonTime, stepMs: 60000, pixelWidth: res.w, pixelHeight: res.h });
                verify(inView.inFrame && inView.visible, "the Moon is in frame at moonTime, " + res.w + "×" + res.h);
                const out = SkyBodies.moonImageSpeed({ camera: camera, timeMs: noMoonTime, stepMs: 60000, pixelWidth: res.w, pixelHeight: res.h });
                verify(!out.inFrame, "the Moon is out of frame at noMoonTime, " + res.w + "×" + res.h);
            }
            compare(Sky.exposureAt(0, 0, moonTime).dark, 0, "day at moonTime");
            compare(Sky.exposureAt(0, 0, noMoonTime).dark, 0, "day at noMoonTime");
            verify(Pacing.skyEntersPacing(Sky.exposureAt(0, 0, darkMoonTime).dark), "dark at darkMoonTime");
        }

        // No view of this test made a live-cloud request.
        function cleanupTestCase() {
            compare(JSON.stringify(Clouds.sharedHub.requestLog), "[]", "live-cloud requests were made");
        }

        // --- Loading ------------------------------------------------------------------------

        function test_moonOutOfFrame() {
            const r = create({ clockStart: noMoonTime, skyMoonMap: fixture("moon-load-0.jpg") });
            compare(image(r).source.toString(), "", "the map is not requested with the Moon out of frame");
            compare(image(r).status, Image.Null);
            verify(!bodies(r).moonMapRequested);
            verify(!moonDisc(r).visible, "no Moon drawn");
        }

        function test_moonInFrameLoadsOnce() {
            const r = create({ clockStart: noMoonTime, skyMoonMap: fixture("moon-load-1.jpg") });
            settle(200);
            compare(setClock(r, moonTime), 2, "one update for the clock change and one when the map is ready");
            compare(image(r).status, Image.Ready, "the map is loaded");
            verify(bodies(r).moonDrawn && moonDisc(r).visible, "the Moon is drawn");

            // Out of frame and back: only the clock changes cost updates; the map is kept.
            const source = image(r).source.toString();
            statusSpy.target = image(r);
            statusSpy.clear();
            compare(setClock(r, noMoonTime), 1, "the Moon leaves the frame");
            verify(!moonDisc(r).visible, "no Moon out of frame");
            compare(image(r).source.toString(), source, "the map is kept");
            compare(image(r).status, Image.Ready);
            compare(setClock(r, moonTime), 1, "the Moon is back");
            compare(statusSpy.count, 0, "the map's status did not change");
            verify(moonDisc(r).visible, "the Moon is drawn again");
        }

        function test_pausedDuringLoad() {
            // A map no other view loads, so it is not in Qt's pixmap cache and loads asynchronously.
            const r = create({ clockStart: noMoonTime, skyMoonMap: fixture("moon-load-2.jpg") });
            settle(200);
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
            r.view.clockStart = moonTime;
            tryVerify(() => r.view.paused, 5000, "the view did not pause");
            image(r).sourceChanged.disconnect(pauseOnRequest);
            compare(statusAtPause, Image.Loading, "paused while the map loads");
            drainFrames(r.view.Window.window);
            const updates = r.scheduler.updateCount;
            frameSpy.clear();
            tryVerify(() => image(r).status === Image.Ready, 30000, "the map did not load");
            wait(1000);
            compare(frameSpy.count, 0, "frames while paused");
            compare(r.scheduler.updateCount, updates, "updates while paused");
            verify(!moonDisc(r).visible, "the Moon is not drawn before an update");
            wait(300);

            r.view.pauseRequested = false;
            verify(!r.view.paused);
            compare(r.scheduler.updateCount, updates + 1, "one update on resume");
            verify(moonDisc(r).visible, "the Moon is drawn after the update");
            wait(1000);
            verify(frameSpy.count >= 1, "a frame rendered on resume");
            compare(r.scheduler.updateCount, updates + 1);
        }

        function test_loadError() {
            // ignoreWarning consumes the first matching warning; failOnWarning fails the test on any further one.
            ignoreWarning(warning);
            failOnWarning(warning);
            const r = create({ clockStart: noMoonTime, skyMoonMap: fixture("moon-missing.jpg") });
            settle(200);
            compare(setClock(r, moonTime), 1, "one update for the clock change, none for the error");
            compare(image(r).status, Image.Error, "the map ends in an error");
            verify(!bodies(r).moonDrawn && !moonDisc(r).visible, "the Moon is not drawn");
            verify(sky(r).ready, "the stars are drawn");
            statusSpy.target = image(r);
            statusSpy.clear();
            compare(setClock(r, noMoonTime), 1);
            compare(setClock(r, moonTime), 1);
            compare(statusSpy.count, 0, "the map is not loaded again");
        }

        function test_nightSkyOff() {
            const r = create({ clockStart: moonTime, nightSky: false });
            for (const name of ["nightSky", "skyBodies", "skyMoon", "skyMoonImage", "skyPlanet:venus", "skyPlanet:jupiter"])
                compare(findChild(r.view, name), null, "no " + name + " with the night sky off");
            compare(r.scheduler.moonTermCount, 0, "the Moon's term is not evaluated");
            compare(setClock(r, noMoonTime), 1);
            compare(r.scheduler.moonTermCount, 0);
        }

        function test_switchOffReleases() {
            const r = create({ clockStart: moonTime, skyMoonMap: fixture("moon-load-3.jpg") });
            tryVerify(() => bodies(r).moonDrawn, 30000, "the Moon is drawn");
            r.view.nightSky = false;
            for (const name of ["skyBodies", "skyMoon", "skyMoonImage", "skyPlanet:mercury"])
                tryVerify(() => findChild(r.view, name) === null, 5000, name + " was not released");
        }

        // --- The day term -----------------------------------------------------------------

        function test_dayTerm_data() {
            return [landscape4k, portrait4k].map(res => ({ tag: res.name, res: res }));
        }

        // The Moon in frame by day binds: its term is shorter than the globe's.
        function test_dayTerm(data) {
            const raw = rule(data.res, moonTime, 1, true);
            verify(raw.moon.inFrame && raw.moon.visible && raw.moon.pxPerSec > 0, "the Moon is in frame and moving");
            verify(raw.interval < raw.globe, "the Moon binds: " + raw.interval + " < " + raw.globe);
            const timeScale = raw.interval / targetInterval;
            const warped = rule(data.res, moonTime, timeScale, true);
            verify(Math.abs(warped.interval - targetInterval) < 1e-6, "neither clamp binds: " + warped.interval);
            const r = create({ clockStart: moonTime, timeScale: timeScale, pixelWidth: data.res.w, pixelHeight: data.res.h });
            verify(r.scheduler.moonPxPerSec > 0, "the scheduler's Moon speed: " + r.scheduler.moonPxPerSec);
            verify(Math.abs(r.scheduler.intervalMs / targetInterval - 1) < 0.02, "scheduler interval " + r.scheduler.intervalMs);
            drainFrames(r.view.Window.window);
            const evaluations = r.scheduler.moonTermCount;
            const run = followUpdates(r, period / targetInterval);
            console.log("skybodies day term " + data.tag + ": the Moon at " + raw.moon.pxPerSec.toFixed(4) + " px/s; computed "
                + Pacing.framesPerMinute(raw.interval).toFixed(3) + " fpm (globe alone " + Pacing.framesPerMinute(raw.globe).toFixed(3)
                + "), measured " + runFpm(run, timeScale) + " fpm (" + runText(run) + " at time warp "
                + timeScale.toFixed(3) + ")");
            checkRate(run, data.tag, t => rule(data.res, t, timeScale, true).interval);
            compare(r.scheduler.moonTermCount - evaluations, run.updates, "the term is evaluated once by each update");
        }

        // Without the Moon in frame by day: the globe's interval, while the term is evaluated.
        function test_dayWithoutMoon() {
            const raw = rule(landscape4k, noMoonTime, 1, true);
            verify(!raw.moon.inFrame, "the Moon is out of frame");
            compare(raw.interval, raw.globe);
            const timeScale = raw.globe / targetInterval;
            const r = create({ clockStart: noMoonTime, timeScale: timeScale, pixelWidth: landscape4k.w, pixelHeight: landscape4k.h });
            verify(r.scheduler.moonTermCount > 0, "the term is evaluated by day");
            compare(r.scheduler.moonPxPerSec, 0);
            verify(Math.abs(r.scheduler.intervalMs - targetInterval) < 1e-6, "the globe's interval: " + r.scheduler.intervalMs);
            drainFrames(r.view.Window.window);
            const evaluations = r.scheduler.moonTermCount;
            const run = followUpdates(r, period / targetInterval);
            console.log("skybodies by day without the Moon: " + runText(run) + ", the term evaluated "
                + (r.scheduler.moonTermCount - evaluations) + " times");
            checkRate(run, "without the Moon", t => rule(landscape4k, t, timeScale, true).globe);
            compare(r.scheduler.moonTermCount - evaluations, run.updates, "the term is evaluated once by each update");
            compare(r.scheduler.moonPxPerSec, 0, "the Moon stays out of frame");
        }

        // A dark view with the Moon in frame: the sky's interval, the Moon's term never evaluated.
        function test_darkWithMoon_data() {
            return [landscape4k, portrait4k].map(res => ({ tag: res.name, res: res }));
        }

        function test_darkWithMoon(data) {
            const camera = Object.assign({}, place, Camera.VIEWS.wholeEarth);
            const moon = SkyBodies.moonImageSpeed({ camera: camera, timeMs: darkMoonTime, stepMs: 60000, pixelWidth: data.res.w,
                pixelHeight: data.res.h });
            verify(moon.inFrame && moon.visible, "the Moon is in frame in the dark view");
            const raw = rule(data.res, darkMoonTime, 1, true);
            compare(raw.moon, null, "not evaluated while dark");
            const timeScale = raw.interval / targetInterval;
            const r = create({ clockStart: darkMoonTime, timeScale: timeScale, pixelWidth: data.res.w, pixelHeight: data.res.h });
            verify(Math.abs(r.scheduler.intervalMs - targetInterval) < 1e-6, "the sky's interval: " + r.scheduler.intervalMs);
            drainFrames(r.view.Window.window);
            const run = followUpdates(r, period / targetInterval);
            console.log("skybodies dark with the Moon " + data.tag + ": " + runText(run) + ", the Moon's term evaluated "
                + r.scheduler.moonTermCount + " times");
            checkRate(run, data.tag, t => rule(data.res, t, timeScale, true).interval);
            compare(r.scheduler.moonTermCount, 0, "the Moon's term is not evaluated in a dark view");
        }

        // Paused with the Moon in frame by day: nothing at all, then one update on resume.
        function test_pausedWithMoonByDay() {
            const raw = rule(landscape4k, moonTime, 1, true);
            const timeScale = raw.interval / 300;
            const r = create({ clockStart: moonTime, timeScale: timeScale, pixelWidth: landscape4k.w, pixelHeight: landscape4k.h });
            verify(countFrames(900) >= 2, "the Moon's term draws before the pause");
            r.view.pauseRequested = true;
            verify(r.view.paused);
            drainFrames(r.view.Window.window);
            const updates = r.scheduler.updateCount, evaluations = r.scheduler.moonTermCount;
            compare(countFrames(period), 0, "frames while paused");
            compare(r.scheduler.updateCount, updates, "updates while paused");
            compare(r.scheduler.moonTermCount, evaluations, "no evaluation while paused");
            verify(!r.scheduler.timerRunning, "timer stopped");
            wait(300);
            r.view.pauseRequested = false;
            verify(!r.view.paused);
            compare(r.scheduler.updateCount, updates + 1, "one update on resume");
        }

        // The night sky off: the term is never evaluated and the interval is the globe's.
        function test_nightSkyOffInterval() {
            const raw = rule(landscape4k, moonTime, 1, false);
            const timeScale = raw.globe / targetInterval;
            const r = create({ clockStart: moonTime, timeScale: timeScale, pixelWidth: landscape4k.w, pixelHeight: landscape4k.h,
                nightSky: false });
            verify(Math.abs(r.scheduler.intervalMs - targetInterval) < 1e-6, "the globe's interval: " + r.scheduler.intervalMs);
            drainFrames(r.view.Window.window);
            const run = followUpdates(r, period / targetInterval);
            console.log("skybodies with the night sky off: " + runText(run));
            checkRate(run, "the night sky off", t => rule(landscape4k, t, timeScale, false).globe);
            compare(r.scheduler.moonTermCount, 0, "the Moon's term is not evaluated");
            compare(r.scheduler.moonPxPerSec, 0);
        }
    }
}
