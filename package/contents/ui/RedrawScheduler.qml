// SPDX-License-Identifier: MIT
// The redraw scheduler of EarthView: the only reader of the clock and the only source of
// the renderer's time and camera inputs (its read-only `timeMs` and `camera`). After each
// update it re-arms one single-shot Timer with the time until the picture moves one
// device pixel (pacing.mjs): the globe's interval or, with the night sky on and the view dark
// at the update's instant, the shorter of the globe's and the sky's; with the night sky on, by day,
// while the Moon is in frame and visible, the shorter of the globe's and the Moon's (skybodies.mjs
// moonImageSpeed, evaluated only then); with the solar eclipse on,
// while an eclipse is in progress and its shadow in frame at the update's instant, the shorter
// of that and the shadow's; a FrameAnimation runs only while a boost lasts; every pause
// signal stops both. Non-visual: an Item only so that the Window and Screen attached
// properties and the effective visibility of the view are available. A change of the
// camera's target (place, view parameters, motion, sun offset) starts a camera flight
// (flight.mjs): the shown camera approaches the target over wall-clock time while the
// boost runs, and the boost ends when the flight has settled. With minuteTicks (the info
// line) the single-shot timer is also armed to fire at the next minute boundary of the clock,
// so the minute value changes on the minute with no timer of its own. In the Earth & Moon view
// (earthMoon) the target is that view's own camera (earthmoon.mjs): the place, the view
// parameters and the motion do not move it, a change of them posts no update, entering and leaving
// the view is a cut (no flight), and the interval is the view's own (pacing.mjs
// earthMoonIntervalMs, with the eclipse's term). The two ISS views (issView) place their own cameras in
// the same way: the target is the view's camera (iss.mjs issViewParams) for the station on the orbit
// issViewOrbit, and the interval is the time in which the ground's fastest point in the frame moves one
// pixel (pacing.mjs issViewIntervalMs) and nothing else, evaluated on entering, when the orbit, the size,
// the time scale or a limit changes, and after a minute of clock time. An update first emits
// aboutToUpdate, in which the owner sets the body and the orbit this update shows; while an ISS view has
// no orbit then, the update ends there (waiting): nothing is written, no frame is requested and the
// timer stands still, so the picture before it stays until the owner asks for the next update. With another body shown instead of the Earth
// (body), "sun" follows the body's sub-solar point and "fromEarth" (as seen from the Earth) its
// sub-Earth point with the light-time (bodylook.mjs bodyStateForMotion), the one-pixel rule uses the
// body's rotation, sub-solar and sub-Earth rates (pacing.mjs, the bodies section), the dark test
// uses the body's Sun of the motion's state, the Moon's day term and the eclipse's term do not
// enter, and a change of the body is a cut. With bandAnimation, for Jupiter and Saturn the band
// flow's fastest point enters the one-pixel rule (pacing.mjs bandIntervalMs), with no floor. With
// the Sun shown (body "sun", motions "fixed" and "orbit" only) the still camera has no motion term,
// the sky never enters (sky.mjs exposureAt gives the Sun's always-day exposure), and with
// sunGranulation the granulation's image speed enters the one-pixel rule (pacing.mjs
// sunGranulationPxPerSec through redrawIntervalMs's featurePxPerSec), with no floor. With an orbit of
// the ISS to show (issOrbit) and the Earth shown, in every view of it, the station's marker enters
// last: while it is shown the timer is armed with at most the time in which it moves 4 logical pixels,
// and while it is hidden with at most the time until it appears (pacing.mjs issMarkerIntervalMs over the
// interval of all other terms). See
// docs/pacing.md and docs/camera.md.
import QtQuick
import QtQuick.Window
import "pacing.mjs" as Pacing
import "astronomy.mjs" as Astronomy
import "sky.mjs" as Sky
import "skybodies.mjs" as SkyBodies
import "config.mjs" as Config
import "flight.mjs" as Flight
import "earthmoon.mjs" as EarthMoon
import "bodylook.mjs" as BodyLook
import "iss.mjs" as Iss

Item {
    id: root

    // --- Inputs -----------------------------------------------------------------------

    // The place and the view (degrees, camera.mjs parameters).
    property real placeLat: 0
    property real placeLon: 0
    property real zoom: 1
    property real pitch: 0
    property real heading: 0
    property real tilt: 0
    property real fov: 30
    property real shiftX: 0
    property real shiftY: 0

    // Motion and limits (pacing.mjs).
    property string motion: Pacing.DEFAULT_MOTION
    property real orbitSpeed: Pacing.DEFAULT_ORBIT_SPEED
    property real sunOffset: Pacing.DEFAULT_SUN_OFFSET
    property real maxFps: Pacing.DEFAULT_MAX_FPS
    property real maxIntervalMs: Pacing.DEFAULT_MAX_INTERVAL_MS

    // The view's size in device pixels.
    property real pixelWidth: 0
    property real pixelHeight: 0

    // Clock: clockStart is the instant (ms since the Unix epoch) the clock shows when it is
    // set or the scheduler starts; NaN means the real time. timeScale is simulated seconds
    // per real second (1 = real time, 0 = frozen).
    property real clockStart: NaN
    property real timeScale: 1

    // Test input: milliseconds added to every reading of the system clock. A change is not
    // announced, as a system clock that is set is not: nothing updates and no timer is re-armed.
    property real systemClockOffsetMs: 0

    // Explicit pause request (wrapper, tests, later code).
    property bool pauseRequested: false

    // Minute ticks (the info line): while true, every update writes minuteMs and the timer
    // fires at the latest at the next minute boundary of the clock. Off by default and then
    // without any effect on the schedule.
    property bool minuteTicks: false

    // Night sky: while true and the view is dark (sky.mjs exposureAt().dark above
    // pacing.mjs SKY_PACING.darkAbove), the night sky's motion enters the one-pixel rule; while
    // true and the view is not dark, the Moon's motion does while the Moon is in frame and visible
    // (pacing.mjs moonEntersPacing). Off by default and then without any effect on the schedule.
    property bool nightSky: false

    // Solar eclipse: while true, a solar eclipse is in progress and the shadow is in frame
    // (pacing.mjs eclipseIntervalMs), the shadow's motion enters the one-pixel rule. Off by
    // default and then without any effect on the schedule.
    property bool solarEclipse: false

    // The Earth & Moon view: while true, the target camera is earthmoon.mjs earthMoonParams for the
    // instant and the view's size; the place, the view parameters, the motion, the orbit speed and
    // the sun offset do not move it and their changes post no update; switching it is a cut. Off by
    // default and then without any effect.
    property bool earthMoon: false

    // The ISS view shown (camera.mjs ISS_VIEW_IDS; "" for none) and the orbit it flies (sgp4.mjs
    // initOrbit() with a position at the instant shown; null while there is none yet). While issView is
    // set, the target camera is iss.mjs issViewParams for the station at the instant and the view's size;
    // the place, the view parameters, the motion, the orbit speed and the sun offset do not move it and
    // their changes post no update. A change of issView is a cut. A change of the orbit posts no update:
    // the owner sets it in aboutToUpdate. "" (the default) is without any effect.
    property string issView: ""
    property var issViewOrbit: null

    // The body shown (config.mjs CONFIG_BODIES): "earth" (the default) or another body, whose
    // rotation and sub-solar point the motion and the pacing use (effectiveBody: unknown → earth),
    // or "sun", whose still camera turns nothing. A change is a cut with the next update.
    property string body: "earth"

    // The band animation of Jupiter and Saturn: while true and the body has a band flow, the flow's
    // fastest point enters the one-pixel rule (pacing.mjs bandIntervalMs). Off by default and then
    // without any effect on the schedule.
    property bool bandAnimation: false

    // The Sun's granulation: while true and the body is the Sun, the granulation's image speed at the
    // disc's centre (pacing.mjs sunGranulationPxPerSec for the target zoom and pitch) enters the
    // one-pixel rule. EarthView sets it while the procedural disc is drawn. Without effect for every
    // other body.
    property bool sunGranulation: false

    // The ISS's marker: the orbit it is drawn from (sgp4.mjs initOrbit(); null for none), whose marker
    // enters the interval (pacing.mjs issMarkerIntervalMs), and the device pixels per logical pixel,
    // which its step and its size follow. EarthView sets the orbit in the update that draws it, before the
    // interval is computed; a change posts no update. Without an orbit and with another body nothing is
    // evaluated.
    property var issOrbit: null
    property real issPixelScale: 1

    // Debug frame counter: off by default and then without any cost. Every line holds one view of one body: the
    // update that shows a change of the camera's target or a cut starts the period again, and so does every
    // update of a flight (restartPeriod). Other settings do not.
    property bool debugFrameCounter: false
    property int debugLogPeriodMs: 60000

    // --- Outputs: the renderer inputs ---------------------------------------------------

    // The instant to show (ms since the Unix epoch; NaN before the first update) and the
    // camera for it (camera.mjs parameters; null before the first update).
    readonly property real timeMs: priv.timeMs
    // The start of the minute of timeMs (ms since the Unix epoch), written by each update while
    // minuteTicks is true; NaN otherwise.
    readonly property real minuteMs: priv.minuteMs
    readonly property var camera: priv.camera
    // Emitted by every update once its instant timeMs is read and before the inputs and the target camera
    // are: the owner sets here what the target depends on (the body drawn, the ISS view's orbit), so that
    // the update shows it.
    signal aboutToUpdate(real timeMs)
    // Emitted after every update: the view renders exactly one frame for it, also when
    // the values did not change.
    signal frameRequested()
    // Emitted after the clock was re-based (clockStart or timeScale changed): now() may
    // have jumped, so time-based schedules elsewhere (the cloud layer) re-evaluate.
    signal clockRebased()

    // --- State (read-only) --------------------------------------------------------------

    readonly property string effectiveBody: Config.CONFIG_BODIES.indexOf(root.body) >= 0 ? root.body : Config.DEFAULT_BODY
    // The motion of the body (pacing.mjs motionsFor): "fromEarth" acts as the default with the Earth,
    // "sun" and "fromEarth" act as the default with the Sun (config.mjs resolves the motion first; a
    // test input reaching the scheduler is resolved the same way).
    readonly property string effectiveMotion: Pacing.motionsFor(root.effectiveBody).indexOf(root.motion) >= 0
        ? root.motion : Pacing.DEFAULT_MOTION
    // The effective motion as of the last update (the motion of the instant and camera shown).
    readonly property string shownMotion: priv.shownMotion
    // The orbit speed in effect, made safe (degrees per second; signed), whatever the motion.
    readonly property real shownOrbitSpeed: priv.orbitSpeed
    readonly property bool otherBody: root.effectiveBody !== Config.DEFAULT_BODY
    readonly property var pauseInfo: Pacing.pauseState({
            itemVisible: root.visible,
            inWindow: root.Window.window !== null,
            windowHidden: root.Window.visibility === Window.Hidden,
            windowMinimized: root.Window.visibility === Window.Minimized,
            appSuspended: Application.state === Qt.ApplicationSuspended,
            appHidden: Application.state === Qt.ApplicationHidden,
            requested: root.pauseRequested
        })
    readonly property bool paused: root.pauseInfo.paused
    readonly property var pauseReasons: root.pauseInfo.reasons
    // Last computed redraw interval, real milliseconds (unrounded).
    readonly property real intervalMs: priv.intervalMs
    readonly property bool timerRunning: redrawTimer.running
    // The interval the single-shot timer was last armed with, whole milliseconds.
    readonly property int timerIntervalMs: redrawTimer.interval
    readonly property bool boosting: (priv.boostUntilReal > 0 || priv.flightUntilReal > 0) && !root.paused
    // Frames swapped per minute in the last debug log period (0 when the counter is off).
    readonly property real framesPerMinute: priv.framesPerMinute
    // True while the debug log timer runs (only with debugFrameCounter).
    readonly property bool counterRunning: logTimer.running
    // Scheduler updates since start (each writes the inputs and requests one frame).
    readonly property int updateCount: priv.updateCount
    // The orbit's origin: the camera is at orbitBaseLon at the instant orbitOriginMs.
    readonly property real orbitOriginMs: priv.orbitOriginMs
    readonly property real orbitBaseLon: priv.orbitBaseLon
    // Camera flight: whether one is in progress, its duration (real ms; of the current or
    // the last flight, 0 before the first) and its start (real ms since the Unix epoch).
    readonly property bool flying: priv.flying
    readonly property real flightDurationMs: priv.flightDurationMs
    readonly property real flightStartReal: priv.flightStartReal
    // The target camera of the last update (the camera shown once no flight is in progress):
    // the inputs made safe by Config.safeInputs, the longitude of the motion mode; in the Earth &
    // Moon view that view's camera.
    readonly property var targetCamera: priv.targetCamera
    // The earthMoon input as of the last update.
    readonly property bool earthMoonActive: priv.earthMoonActive
    // The issView input as of the last update.
    readonly property string shownIssView: priv.shownIssView
    // The view places its own camera (the Earth & Moon view, an ISS view): the place, the view parameters
    // and the motion do not move it.
    readonly property bool ownCamera: root.earthMoon || root.issView !== ""
    // The Moon's day term: its image speed in device pixels per simulated second as of the last
    // update (skybodies.mjs moonImageSpeed; 0 when the term was not evaluated or the Moon is not in
    // frame and visible), and how often the term has been evaluated (only with the night sky on in
    // a view that is not dark).
    readonly property real moonPxPerSec: priv.moonPxPerSec
    readonly property int moonTermCount: priv.moonTermCount
    // The ISS marker's term: its image speed in device pixels per simulated second as of the last
    // update (pacing.mjs issMarkerTerm; 0 when the term was not evaluated, needed no speed or the marker
    // is not shown), and how often the term has been evaluated (only with an orbit and the Earth shown).
    readonly property real issPxPerSec: priv.issPxPerSec
    readonly property int issTermCount: priv.issTermCount
    // How often the ground's speed has been evaluated for the interval of an ISS view.
    readonly property int issViewTermCount: priv.issViewTermCount

    // --- Clock ----------------------------------------------------------------------------

    // The clock is a pair of instants, simStart and realStart, and the time scale. This file is the
    // only one of the package that reads the system clock, in systemNow() alone. Wherever an instant
    // of the clock goes with a real one, both come from one read: two reads can lie a millisecond
    // apart, and the clock would keep that difference.

    // The system clock, ms since the Unix epoch: the "real" instants of this file. It can be set at
    // any time, back or forwards, while the timer and the animation run on Qt's monotonic clock.
    function systemNow() {
        return Date.now() + root.systemClockOffsetMs;
    }

    // The current instant of the scheduler's clock, ms since the Unix epoch.
    function now() {
        return root.clockAt(root.systemNow());
    }

    // The instant the clock shows at the real instant realMs (a value of systemNow()).
    function clockAt(realMs) {
        return priv.simStart + (realMs - priv.realStart) * priv.timeScale;
    }

    // The inputs made safe for the camera and pacing maths (config.mjs): non-finite values
    // replaced, every value within the camera maths' domain.
    function inputs() {
        return Config.safeInputs({
            placeLat: root.placeLat,
            placeLon: root.placeLon,
            zoom: root.zoom,
            pitch: root.pitch,
            heading: root.heading,
            tilt: root.tilt,
            fov: root.fov,
            shiftX: root.shiftX,
            shiftY: root.shiftY,
            orbitSpeed: root.orbitSpeed,
            sunOffset: root.sunOffset,
            maxFps: root.maxFps,
            maxIntervalMs: root.maxIntervalMs
        });
    }

    function resetClock() {
        const realNow = root.systemNow();
        priv.simStart = isFinite(root.clockStart) ? root.clockStart : realNow;
        priv.realStart = realNow;
    }

    // --- Updates --------------------------------------------------------------------------

    // The body's state the motion shows at timeMs (bodylook.mjs bodyStateForMotion: with the
    // light-time in "fromEarth"), only where the camera needs it ("sun" and "fromEarth" with another
    // body); null otherwise.
    function motionState(timeMs) {
        if (!root.otherBody || (root.effectiveMotion !== "sun" && root.effectiveMotion !== "fromEarth"))
            return null;
        return BodyLook.bodyStateForMotion(root.effectiveBody, root.effectiveMotion, timeMs);
    }

    function cameraLon(timeMs, safe, state) {
        const s = safe ? safe : root.inputs();
        const st = state !== undefined ? state : root.motionState(timeMs);
        return Pacing.cameraLonAt({
            motion: root.effectiveMotion,
            placeLon: s.placeLon,
            timeMs: timeMs,
            orbitOriginMs: priv.orbitOriginMs,
            orbitBaseLon: priv.orbitBaseLon,
            speed: priv.orbitSpeed,
            subsolarLon: root.effectiveMotion !== "sun" ? 0 : st !== null ? st.sun.lon : Astronomy.subsolarOfDate(timeMs).lon,
            sunOffset: s.sunOffset,
            subEarthLon: st !== null ? st.earth.lon : 0
        });
    }

    // The target camera at the instant timeMs: the motion's latitude (the place's, or the sub-Earth
    // point's in "fromEarth") and longitude and the view parameters, all made safe; in the Earth &
    // Moon view its own camera for the instant and the view's size (earthmoon.mjs), and in an ISS view
    // that view's (iss.mjs), which needs issViewOrbit.
    function targetAt(timeMs, safe) {
        if (root.issView !== "")
            return Iss.issViewParams(root.issView, Iss.stationShown(root.issViewOrbit, timeMs), root.pixelWidth, root.pixelHeight);
        if (root.earthMoon)
            return EarthMoon.earthMoonParams(timeMs, root.pixelWidth, root.pixelHeight);
        const state = root.motionState(timeMs);
        return {
            lat: Pacing.cameraLatAt({
                motion: root.effectiveMotion,
                placeLat: safe.placeLat,
                subEarthLat: state !== null ? state.earth.lat : 0
            }),
            lon: root.cameraLon(timeMs, safe, state),
            zoom: safe.zoom,
            pitch: safe.pitch,
            heading: safe.heading,
            tilt: safe.tilt,
            fov: safe.fov,
            shiftX: safe.shiftX,
            shiftY: safe.shiftY
        };
    }

    // The redraw interval after an update: the globe's (pacing.mjs redrawIntervalMs) or, with the
    // night sky on, redrawIntervalWithSkyMs for the update's instant and target camera, which adds
    // the sky's term while the view is dark there (sky.mjs exposureAt) and otherwise the Moon's day
    // term while the Moon is in frame and visible (its speed from skybodies.mjs moonImageSpeed for
    // the target camera and the target camera MOON_PACING.stepMs later). With the solar eclipse on,
    // the shorter of that and the eclipse's term (pacing.mjs eclipseIntervalMs, Infinity unless an
    // eclipse is in progress with the shadow in frame) for the update's instant, its target camera
    // and the target camera ECLIPSE_PACING.stepMs later.
    // In the Earth & Moon view the base is the view's own interval (earthMoonInterval) instead of
    // the globe's, the sky's and the Moon's terms. With another body the eclipse's term does not
    // enter, and with the band animation on the shorter of the base and the band term
    // (pacing.mjs bandIntervalMs; Infinity for a body without a band flow). The ISS marker's term comes
    // last, over the interval of all the others. In an ISS view the ground's interval alone counts
    // (issViewInterval).
    function computeInterval(safe) {
        const s = safe ? safe : root.inputs();
        priv.issPxPerSec = 0;
        if (root.issView === "")
            priv.issViewTerm = null;
        if (!(root.pixelWidth > 0 && root.pixelHeight > 0 && isFinite(root.pixelWidth) && isFinite(root.pixelHeight)))
            return s.maxIntervalMs;
        if (root.issView !== "")
            return root.issViewInterval(s);
        const others = root.intervalWithoutIss(s);
        if (root.issOrbit === null || root.otherBody || !isFinite(priv.timeMs) || priv.targetCamera === null)
            return others;
        const term = Pacing.issMarkerTerm({
            orbit: root.issOrbit,
            timeMs: priv.timeMs,
            cameraAt: t => t === priv.timeMs ? priv.targetCamera : root.targetAt(t, s),
            pixelWidth: root.pixelWidth,
            pixelHeight: root.pixelHeight,
            pixelScale: root.issPixelScale > 0 ? root.issPixelScale : 1,
            baseMs: others,
            maxFps: s.maxFps,
            timeScale: priv.timeScale
        });
        priv.issTermCount += 1;
        priv.issPxPerSec = term.pxPerSec;
        return term.intervalMs;
    }

    // The interval of an ISS view (pacing.mjs issViewIntervalMs) for the update's instant. It hardly
    // changes within a minute, so it is kept, and evaluated again only when what it depends on has changed
    // or the clock is ISS_VIEW_PACING.renewMs away from the last evaluation. The frame rate is limited to
    // the default maximum also where maxFps is higher ("Maximum quality").
    function issViewInterval(s) {
        priv.moonPxPerSec = 0;
        const maxFps = Math.min(s.maxFps, Pacing.DEFAULT_MAX_FPS), held = priv.issViewTerm;
        if (held !== null && held.view === root.issView && held.orbit === root.issViewOrbit
                && held.pixelWidth === root.pixelWidth && held.pixelHeight === root.pixelHeight
                && held.timeScale === priv.timeScale && held.maxFps === maxFps && held.maxIntervalMs === s.maxIntervalMs
                && Math.abs(priv.timeMs - held.timeMs) < Pacing.ISS_VIEW_PACING.renewMs)
            return held.intervalMs;
        const term = {
            view: root.issView,
            orbit: root.issViewOrbit,
            timeMs: priv.timeMs,
            pixelWidth: root.pixelWidth,
            pixelHeight: root.pixelHeight,
            maxFps: maxFps,
            maxIntervalMs: s.maxIntervalMs,
            timeScale: priv.timeScale,
            intervalMs: 0
        };
        term.intervalMs = Pacing.issViewIntervalMs(term);
        priv.issViewTerm = term;
        priv.issViewTermCount += 1;
        return term.intervalMs;
    }

    // The interval of every term but the ISS marker's (see computeInterval).
    function intervalWithoutIss(s) {
        const base = Math.min(root.earthMoon ? root.earthMoonInterval(s) : root.baseInterval(s), Pacing.bandIntervalMs({
            body: root.effectiveBody,
            bandAnimation: root.bandAnimation,
            zoom: s.zoom,
            pitch: s.pitch,
            pixelWidth: root.pixelWidth,
            pixelHeight: root.pixelHeight,
            maxFps: s.maxFps,
            maxIntervalMs: s.maxIntervalMs,
            timeScale: priv.timeScale
        }));
        if (!root.solarEclipse || root.otherBody || !isFinite(priv.timeMs) || priv.targetCamera === null)
            return base;
        return Math.min(base, Pacing.eclipseIntervalMs({
            timeMs: priv.timeMs,
            camera: priv.targetCamera,
            cameraLater: root.targetAt(priv.timeMs + Pacing.ECLIPSE_PACING.stepMs, s),
            pixelWidth: root.pixelWidth,
            pixelHeight: root.pixelHeight,
            maxFps: s.maxFps,
            maxIntervalMs: s.maxIntervalMs,
            timeScale: priv.timeScale
        }));
    }

    // The Earth & Moon view's interval (pacing.mjs earthMoonIntervalMs) for the update's instant,
    // its target camera and the target camera EARTH_MOON_PACING.stepMs later, with the stars' term
    // while the night sky is on and the view is dark at the target camera (sky.mjs exposureAt).
    function earthMoonInterval(s) {
        if (!isFinite(priv.timeMs) || priv.targetCamera === null)
            return s.maxIntervalMs;
        const dark = Sky.exposureAt(priv.targetCamera.lat, priv.targetCamera.lon, priv.timeMs).dark;
        return Pacing.earthMoonIntervalMs({
            timeMs: priv.timeMs,
            camera: priv.targetCamera,
            cameraLater: root.targetAt(priv.timeMs + Pacing.EARTH_MOON_PACING.stepMs, s),
            pixelWidth: root.pixelWidth,
            pixelHeight: root.pixelHeight,
            skyTerm: root.nightSky && Pacing.skyEntersPacing(dark),
            maxFps: s.maxFps,
            maxIntervalMs: s.maxIntervalMs,
            timeScale: priv.timeScale
        });
    }

    // The globe's interval, or the globe's and the sky's or the Moon's (see computeInterval). With
    // another body: its rotation and sub-solar or sub-Earth rate for the instant of the update, the
    // Sun of the motion's state for the dark test (with the light-time in "fromEarth"), and no Moon's
    // day term (the night sky draws no Moon then). With the Sun: no motion term in "fixed", the
    // always-day exposure for the dark test (the sky never enters) and, with sunGranulation, the
    // granulation's image speed as the feature term.
    function baseInterval(s) {
        priv.moonPxPerSec = 0;
        const featurePxPerSec = root.effectiveBody === "sun" && root.sunGranulation && root.pixelWidth > 0 && root.pixelHeight > 0
            ? Pacing.sunGranulationPxPerSec({ zoom: s.zoom, pitch: s.pitch, pixelWidth: root.pixelWidth, pixelHeight: root.pixelHeight })
            : 0;
        if (root.nightSky && isFinite(priv.timeMs) && priv.targetCamera !== null) {
            const dark = Sky.exposureAt(priv.targetCamera.lat, priv.targetCamera.lon, priv.timeMs, root.effectiveBody,
                root.effectiveMotion === "fromEarth").dark;
            let moon = null;
            if (!root.otherBody && !Pacing.skyEntersPacing(dark)) {
                const speed = SkyBodies.moonImageSpeed({
                    camera: priv.targetCamera,
                    cameraLater: root.targetAt(priv.timeMs + Pacing.MOON_PACING.stepMs, s),
                    timeMs: priv.timeMs,
                    stepMs: Pacing.MOON_PACING.stepMs,
                    pixelWidth: root.pixelWidth,
                    pixelHeight: root.pixelHeight
                });
                priv.moonTermCount += 1;
                priv.moonPxPerSec = speed.pxPerSec;
                moon = { nightSky: true, inFrame: speed.inFrame, visible: speed.visible, pxPerSec: speed.pxPerSec };
            }
            return Pacing.redrawIntervalWithSkyMs({
                motion: root.effectiveMotion,
                speed: priv.orbitSpeed,
                camera: priv.targetCamera,
                pixelWidth: root.pixelWidth,
                pixelHeight: root.pixelHeight,
                maxFps: s.maxFps,
                maxIntervalMs: s.maxIntervalMs,
                timeScale: priv.timeScale,
                dark: dark,
                moon: moon,
                body: root.effectiveBody,
                timeMs: priv.timeMs,
                featurePxPerSec: featurePxPerSec
            });
        }
        return Pacing.redrawIntervalMs({
            motion: root.effectiveMotion,
            speed: priv.orbitSpeed,
            zoom: s.zoom,
            pitch: s.pitch,
            pixelWidth: root.pixelWidth,
            pixelHeight: root.pixelHeight,
            maxFps: s.maxFps,
            maxIntervalMs: s.maxIntervalMs,
            timeScale: priv.timeScale,
            body: root.effectiveBody,
            timeMs: priv.timeMs,
            featurePxPerSec: featurePxPerSec
        });
    }

    // The one place that sets the renderer inputs: shows the current instant, then
    // re-arms the single-shot timer (unless a boost drives the updates). lateMs is how
    // late the timer fired; the next wait is shortened by it (by at most half an
    // interval), but not by this update's own duration, so on average the period is the interval
    // plus that duration (docs/pacing.md "Scheduling").
    // During a flight the camera is the flight's camera for the wall-clock time since the
    // flight started; the update at or after the settle instant shows the exact target and
    // ends the flight. A pending cut (entering or leaving the Earth & Moon view or an ISS view, a change
    // of the body) comes first: it cancels any pending or running flight and shows the target directly.
    // aboutToUpdate comes before everything that is read for the picture. An ISS view without an orbit
    // after it waits: a pending cut stays for the update that finds one, and nothing else happens.
    // A system clock found before the last update (endIfSetBack) ends a boost or a flight of the old
    // clock first, so that this update lands the flight, or starts a pending one on the new clock.
    function update(lateMs) {
        if (!priv.started || root.paused)
            return;
        const realNow = root.systemNow();
        const t = root.clockAt(realNow);
        root.endIfSetBack(realNow);
        root.aboutToUpdate(t);
        if (root.issView !== "" && root.issViewOrbit === null) {
            root.cancelFlight();
            priv.boostUntilReal = 0;
            redrawTimer.stop();
            return;
        }
        const safe = root.inputs();
        const target = root.targetAt(t, safe);
        priv.earthMoonActive = root.earthMoon;
        priv.shownIssView = root.issView;
        if (priv.cutPending) {
            priv.cutPending = false;
            root.cancelFlight();
        } else if (priv.flightPending) {
            root.beginFlight(target, realNow);
        }
        priv.timeMs = t;
        priv.shownMotion = root.effectiveMotion;
        if (root.minuteTicks)
            priv.minuteMs = Pacing.minuteFloor(t);
        priv.targetCamera = target;
        if (priv.flying) {
            const elapsedMs = realNow - priv.flightStartReal;
            const done = priv.flightUntilReal === 0 || elapsedMs >= priv.flightDurationMs;
            priv.camera = Flight.flightCamera(target, priv.flightOffsets, done ? Infinity : elapsedMs / 1000, priv.flightSettleSec);
            if (done) {
                priv.flying = false;
                priv.flightUntilReal = 0;
            }
        } else {
            priv.camera = target;
        }
        root.frameRequested();
        priv.lastUpdateReal = realNow;
        priv.updateCount += 1;
        // Before this update is counted, so that it is the new period's first. During a flight the change stays
        // pending, so that the period starts with the landing update.
        if (priv.viewChangePending) {
            if (root.debugFrameCounter)
                root.restartPeriod();
            priv.viewChangePending = priv.flying;
        }
        if (root.debugFrameCounter)
            priv.updatesInPeriod += 1;
        priv.intervalMs = root.computeInterval(safe);
        priv.minIntervalMs = 1000 / safe.maxFps;
        if (root.boosting) {
            redrawTimer.stop();
            // An update made when it was due (up to 4 ms early, or late by at most one interval)
            // makes the next one due one frame-rate interval after its due instant, so the
            // updates keep maxFps on average whatever the display's refresh rate. Any other update
            // (the start of a boost, a posted redraw request, an update after a stall) makes the
            // next one due one interval after itself.
            const due = priv.boostDueReal;
            priv.boostDueReal = due > 0 && realNow >= due - 4 && realNow <= due + priv.minIntervalMs
                ? due + priv.minIntervalMs : realNow + priv.minIntervalMs;
        } else {
            priv.boostDueReal = 0;
            const late = lateMs > 0 ? Math.min(lateMs, priv.intervalMs / 2) : 0;
            root.armNext(priv.intervalMs - late, 0);
        }
    }

    // Arms the single-shot timer after an update: with regularMs, the computed interval (real
    // ms from now), or, while minuteTicks is true and the clock runs forwards, with the time
    // until the clock reaches the minute boundary after the last update's instant when that is
    // shorter (elapsedMs: real ms since the last update). The minute term is not shortened by
    // the lateness compensation; 1 ms is added so that the clock has reached the boundary.
    function armNext(regularMs, elapsedMs) {
        if (root.minuteTicks && priv.timeScale > 0 && isFinite(priv.timeMs)) {
            const minuteWaitMs = Math.ceil(Pacing.msToNextMinute(priv.timeMs) / priv.timeScale) + 1 - elapsedMs;
            if (minuteWaitMs < regularMs) {
                priv.minuteDueMs = Pacing.minuteFloor(priv.timeMs) + Pacing.MINUTE_MS;
                root.armTimer(minuteWaitMs);
                return;
            }
        }
        priv.minuteDueMs = NaN;
        root.armTimer(regularMs);
    }

    // The single-shot timer fired. Armed for a minute boundary that the clock has not reached
    // yet, it re-arms for the remainder without an update when the timer fired early (Qt arms a
    // coarse system timer from 2000 ms, which may). A longer remainder than that explains
    // (pacing.mjs earlyFiringWaitMs) means that the system clock was set back: it updates, as in
    // every other case, and the next wait follows the new clock.
    function timerFired() {
        const realNow = root.systemNow();
        const lateMs = realNow - priv.dueReal;
        if (isFinite(priv.minuteDueMs) && root.minuteTicks && priv.timeScale > 0) {
            const waitMs = Pacing.earlyFiringWaitMs({
                remainingMs: (priv.minuteDueMs - root.clockAt(realNow)) / priv.timeScale,
                armedMs: redrawTimer.interval
            });
            if (waitMs > 0) {
                root.armTimer(waitMs);
                return;
            }
        }
        root.update(lateMs);
    }

    // Whether the system clock was set back: realNow, just read, is before the last update. The ends of
    // a boost and of a flight are then instants of the old clock, which the new one reaches only after
    // the length of the step, so both are over; a flight in progress lands with the next update.
    function endIfSetBack(realNow) {
        if (realNow >= priv.lastUpdateReal)
            return false;
        priv.boostUntilReal = 0;
        priv.flightUntilReal = 0;
        priv.lastUpdateReal = realNow;
        return true;
    }

    // Whole milliseconds, rounded up so that the rate never exceeds maxFps on average.
    function armTimer(ms) {
        redrawTimer.interval = Math.max(1, Math.ceil(ms));
        priv.dueReal = root.systemNow() + redrawTimer.interval;
        redrawTimer.restart();
    }

    // Transition hook: one immediate redraw (coalesced: a posted call, not a timer) and,
    // for durationMs > 0, redraws driven by the vsync-paced FrameAnimation until the
    // transition ends; afterwards the single-shot timer takes over again.
    function boost(durationMs) {
        if (durationMs > 0 && !root.paused) {
            const realNow = root.systemNow();
            root.endIfSetBack(realNow);
            priv.boostUntilReal = Math.max(priv.boostUntilReal, realNow + durationMs);
            redrawTimer.stop();
        }
        Qt.callLater(root.update);
    }

    function resetOrbit() {
        priv.orbitOriginMs = root.now();
        priv.orbitBaseLon = root.inputs().placeLon;
    }

    // --- Camera flights ---------------------------------------------------------------------

    // Called by every change of the camera's target. Before the first update and while
    // paused it is a plain redraw request (the next update shows the target: no flight at
    // start-up or on resume). Otherwise the flight starts with the next update, which is
    // posted like a boost(0); several changes in one event-loop turn make one flight to the
    // final target. In a view that places its own camera the target does not depend on these changes:
    // no flight and no update.
    function requestFlight() {
        if (root.ownCamera)
            return;
        if (priv.started) {
            priv.viewChangePending = true;
            if (!root.paused)
                priv.flightPending = true;
        }
        root.boost(0);
    }

    // Called by every change that the next update shows as a cut (see update()).
    function requestCut() {
        priv.cutPending = true;
        priv.viewChangePending = true;
        root.boost(0);
    }

    // Starts a flight from the camera last shown to target at the real instant realNow,
    // replacing any flight in progress. The flight drives the boost: it runs until the
    // flight's settle instant (an external boost keeps its own end). A target within the
    // thresholds of the shown camera makes no flight.
    function beginFlight(target, realNow) {
        priv.flightPending = false;
        const offsets = priv.camera ? Flight.flightOffsets(priv.camera, target) : null;
        const settle = offsets ? Flight.settleSeconds(offsets) : 0;
        if (!(settle > 0)) {
            priv.flying = false;
            priv.flightUntilReal = 0;
            return;
        }
        priv.flightOffsets = offsets;
        priv.flightSettleSec = settle;
        priv.flightStartReal = realNow;
        priv.flightDurationMs = settle * 1000;
        priv.flightUntilReal = realNow + priv.flightDurationMs;
        priv.flying = true;
        redrawTimer.stop();
    }

    function cancelFlight() {
        priv.flightPending = false;
        priv.flying = false;
        priv.flightUntilReal = 0;
    }

    onPausedChanged: {
        if (!priv.started)
            return;
        if (root.paused) {
            redrawTimer.stop();
            priv.boostUntilReal = 0;
            root.cancelFlight();
        } else {
            root.update();
        }
    }

    onClockStartChanged: if (priv.started) { root.resetClock(); root.clockRebased(); root.boost(0); }
    onTimeScaleChanged: {
        if (!priv.started)
            return;
        // Re-base so that the clock continues from the current instant.
        const realNow = root.systemNow();
        priv.simStart = root.clockAt(realNow);
        priv.realStart = realNow;
        priv.timeScale = isFinite(root.timeScale) ? root.timeScale : 1;
        root.clockRebased();
        root.boost(0);
    }
    onOrbitSpeedChanged: {
        if (!priv.started)
            return;
        // Continue from the current camera longitude without a jump.
        const t = root.now();
        if (root.effectiveMotion === "orbit")
            priv.orbitBaseLon = root.cameraLon(t);
        priv.orbitOriginMs = t;
        priv.orbitSpeed = root.inputs().orbitSpeed;
        if (!root.ownCamera)
            root.boost(0);
    }
    // Entering or leaving the Earth & Moon view: a cut with the next update (see update()), which
    // wins over a flight requested in the same event-loop turn; while paused, the resume update
    // makes it.
    onEarthMoonChanged: {
        if (!priv.started)
            return;
        root.requestCut();
    }
    // Entering, leaving and changing between the ISS views: a cut in the same way.
    onIssViewChanged: {
        if (!priv.started)
            return;
        root.requestCut();
    }
    // A change of the body: the orbit starts again from the place, and the next update is a cut
    // (see update()), which wins over the flights the place, the zoom (its fit) and the motion
    // request in the same event-loop turn; while paused, the resume update makes it.
    onEffectiveBodyChanged: {
        if (!priv.started)
            return;
        root.resetOrbit();
        root.requestCut();
    }
    onEffectiveMotionChanged: if (priv.started) { if (root.effectiveMotion === "orbit") root.resetOrbit(); root.requestFlight(); }
    onPlaceLatChanged: if (priv.started) { root.resetOrbit(); root.requestFlight(); }
    onPlaceLonChanged: if (priv.started) { root.resetOrbit(); root.requestFlight(); }
    onZoomChanged: root.requestFlight()
    onPitchChanged: root.requestFlight()
    onHeadingChanged: root.requestFlight()
    onTiltChanged: root.requestFlight()
    onFovChanged: root.requestFlight()
    onShiftXChanged: root.requestFlight()
    onShiftYChanged: root.requestFlight()
    onSunOffsetChanged: root.requestFlight()
    onNightSkyChanged: root.boost(0)
    onBandAnimationChanged: root.boost(0)
    onSolarEclipseChanged: root.boost(0)
    onMaxFpsChanged: root.boost(0)
    onMaxIntervalMsChanged: root.boost(0)
    // On: one update, so the minute value is there at once. Off: no update; the minute value is
    // cleared and a timer armed for a minute boundary is re-armed with the regular interval.
    onMinuteTicksChanged: {
        if (root.minuteTicks) {
            root.boost(0);
            return;
        }
        priv.minuteMs = NaN;
        if (isFinite(priv.minuteDueMs)) {
            priv.minuteDueMs = NaN;
            if (redrawTimer.running)
                root.armTimer(priv.intervalMs - Math.max(0, root.systemNow() - priv.lastUpdateReal));
        }
    }
    onPixelWidthChanged: root.boost(0)
    onPixelHeightChanged: root.boost(0)

    Component.onCompleted: {
        priv.timeScale = isFinite(root.timeScale) ? root.timeScale : 1;
        priv.orbitSpeed = root.inputs().orbitSpeed;
        root.resetClock();
        root.resetOrbit();
        root.resetCounter();
        priv.started = true;
        root.update();
    }

    QtObject {
        id: priv

        property bool started: false
        property real timeMs: NaN
        property string shownMotion: Pacing.DEFAULT_MOTION
        property real minuteMs: NaN
        // The minute boundary (clock ms) the single-shot timer is armed for; NaN when it is
        // armed with the regular interval.
        property real minuteDueMs: NaN
        property var camera: null
        property real simStart: 0
        property real realStart: 0
        property real timeScale: 1
        property real orbitSpeed: 0
        property real orbitOriginMs: 0
        property real orbitBaseLon: 0
        property real intervalMs: 0
        // 1000 / maxFps of the last update (maxFps made safe).
        property real minIntervalMs: 1000 / Pacing.DEFAULT_MAX_FPS
        property real lastUpdateReal: 0
        // When the next update of a boost is due, real ms; 0 = not boosting.
        property real boostDueReal: 0
        property real dueReal: 0
        // End of the external boost (boost(durationMs > 0)), real ms; 0 = none.
        property real boostUntilReal: 0
        property int updateCount: 0
        property real moonPxPerSec: 0
        property int moonTermCount: 0
        property real issPxPerSec: 0
        property int issTermCount: 0
        // The last evaluation of an ISS view's interval: its arguments and intervalMs; null outside the
        // ISS views.
        property var issViewTerm: null
        property int issViewTermCount: 0
        // Camera flight: pending (starts with the next update), in progress, its offsets
        // from the target at its start, settle time (s), start, duration and end (real ms;
        // flightUntilReal 0 = the flight drives no boost).
        property bool flightPending: false
        property bool flying: false
        property var flightOffsets: null
        property real flightSettleSec: 0
        property real flightStartReal: 0
        property real flightDurationMs: 0
        property real flightUntilReal: 0
        property var targetCamera: null
        // A cut is pending (the earthMoon, the issView or the body input changed): the next update shows the
        // target without a flight.
        property bool cutPending: false
        property bool earthMoonActive: false
        property string shownIssView: ""
        // Debug frame counter. viewChangePending: a change of the camera's target or a cut was requested and no
        // update has shown its end yet. It stays set while paused, during a flight (also one that a pause
        // cancels) and while an ISS view waits for an orbit; the updates that find it set start the period again.
        property bool viewChangePending: false
        property int framesInPeriod: 0
        property int updatesInPeriod: 0
        property real periodStartReal: 0
        property real framesPerMinute: 0
    }

    // The single-shot redraw timer, re-armed by every update.
    Timer {
        id: redrawTimer
        repeat: false
        onTriggered: root.timerFired()
    }

    // Per-vsync redraws while a boost lasts (an external boost or a flight), at most maxFps
    // updates per second on average: a tick updates once the next due instant is reached.
    FrameAnimation {
        id: boostAnimation
        running: root.boosting
        onTriggered: {
            const realNow = root.systemNow();
            if (root.endIfSetBack(realNow)) {
                // The boost is over with the old clock: one update, which lands a flight and re-arms
                // the timer.
                root.update();
            } else if (realNow >= Math.max(priv.boostUntilReal, priv.flightUntilReal)) {
                // The boost is over. A flight that has not shown its target yet lands with one
                // update (which re-arms the timer); otherwise the single-shot timer takes over
                // from the last update.
                priv.boostUntilReal = 0;
                priv.flightUntilReal = 0;
                if (priv.flying)
                    root.update();
                else
                    root.armNext(priv.intervalMs - (realNow - priv.lastUpdateReal), realNow - priv.lastUpdateReal);
            } else if (realNow >= priv.boostDueReal - 4) {
                // Up to 4 ms early, so that vsync jitter does not skip a due update.
                root.update();
            }
        }
    }

    // --- Debug frame counter ----------------------------------------------------------

    function resetCounter() {
        priv.framesInPeriod = 0;
        priv.updatesInPeriod = 0;
        priv.periodStartReal = root.systemNow();
    }

    // Discards the period in progress and starts a full one, so that no line holds two views or a flight. The
    // timer starts again with the counts, because logPeriod() takes the elapsed time as at least its period.
    function restartPeriod() {
        root.resetCounter();
        logTimer.restart();
    }

    function logPeriod() {
        // At least the timer's period, also when the system clock was set back within it.
        const elapsed = Math.max(1, root.debugLogPeriodMs, root.systemNow() - priv.periodStartReal);
        priv.framesPerMinute = priv.framesInPeriod * 60000 / elapsed;
        const updatesPerMinute = priv.updatesInPeriod * 60000 / elapsed;
        console.info("earthlive-pacing app=" + Application.name
            + " screen=" + (root.Screen.name || "-")
            + " fpm=" + priv.framesPerMinute.toFixed(1)
            + " updates_pm=" + updatesPerMinute.toFixed(1)
            + " interval_ms=" + priv.intervalMs.toFixed(1)
            + " paused=" + root.paused
            + " reasons=" + (root.pauseReasons.length > 0 ? root.pauseReasons.join(",") : "-"));
        root.resetCounter();
    }

    onDebugFrameCounterChanged: {
        root.resetCounter();
        priv.framesPerMinute = 0;
    }

    Connections {
        target: root.debugFrameCounter ? root.Window.window : null
        function onFrameSwapped() {
            priv.framesInPeriod += 1;
        }
    }

    Timer {
        id: logTimer
        interval: root.debugLogPeriodMs
        repeat: true
        running: root.debugFrameCounter
        onTriggered: root.logPeriod()
    }
}
