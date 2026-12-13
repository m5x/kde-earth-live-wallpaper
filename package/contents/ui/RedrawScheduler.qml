// SPDX-License-Identifier: MIT
// The redraw scheduler of EarthView: the only reader of the clock and the only source of
// the renderer's time and camera inputs (its read-only `timeMs` and `camera`). After each
// update it re-arms one single-shot Timer with the time until the picture moves one
// device pixel (pacing.mjs); a FrameAnimation runs only while a boost lasts; every pause
// signal stops both. Non-visual: an Item only so that the Window and Screen attached
// properties and the effective visibility of the view are available. See docs/pacing.md.
import QtQuick
import QtQuick.Window
import "pacing.mjs" as Pacing
import "astronomy.mjs" as Astronomy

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

    // Explicit pause request (wrapper, tests, later code).
    property bool pauseRequested: false

    // Debug frame counter: off by default and then without any cost.
    property bool debugFrameCounter: false
    property int debugLogPeriodMs: 60000

    // --- Outputs: the renderer inputs ---------------------------------------------------

    // The instant to show (ms since the Unix epoch; NaN before the first update) and the
    // camera for it (camera.mjs parameters; null before the first update).
    readonly property real timeMs: priv.timeMs
    readonly property var camera: priv.camera
    // Emitted after every update: the view renders exactly one frame for it, also when
    // the values did not change.
    signal frameRequested()
    // Emitted after the clock was re-based (clockStart or timeScale changed): now() may
    // have jumped, so time-based schedules elsewhere (the cloud layer) re-evaluate.
    signal clockRebased()

    // --- State (read-only) --------------------------------------------------------------

    readonly property string effectiveMotion: Pacing.MOTIONS.indexOf(root.motion) >= 0 ? root.motion : Pacing.DEFAULT_MOTION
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
    readonly property bool boosting: priv.boostUntilReal > 0 && !root.paused
    // Frames swapped per minute in the last debug log period (0 when the counter is off).
    readonly property real framesPerMinute: priv.framesPerMinute
    // True while the debug log timer runs (only with debugFrameCounter).
    readonly property bool counterRunning: logTimer.running
    // Scheduler updates since start (each writes the inputs and requests one frame).
    readonly property int updateCount: priv.updateCount
    // The orbit's origin: the camera is at orbitBaseLon at the instant orbitOriginMs.
    readonly property real orbitOriginMs: priv.orbitOriginMs
    readonly property real orbitBaseLon: priv.orbitBaseLon

    // --- Clock ----------------------------------------------------------------------------

    // The current instant of the scheduler's clock, ms since the Unix epoch. The only clock
    // read of the package (Date.now()).
    function now() {
        return priv.simStart + (Date.now() - priv.realStart) * priv.timeScale;
    }

    function resetClock() {
        priv.simStart = isFinite(root.clockStart) ? root.clockStart : Date.now();
        priv.realStart = Date.now();
    }

    // --- Updates --------------------------------------------------------------------------

    function cameraLon(timeMs) {
        return Pacing.cameraLonAt({
            motion: root.effectiveMotion,
            placeLon: root.placeLon,
            timeMs: timeMs,
            orbitOriginMs: priv.orbitOriginMs,
            orbitBaseLon: priv.orbitBaseLon,
            speed: priv.orbitSpeed,
            subsolarLon: root.effectiveMotion === "sun" ? Astronomy.subsolarOfDate(timeMs).lon : 0,
            sunOffset: root.sunOffset
        });
    }

    function computeInterval() {
        if (!(root.pixelWidth > 0 && root.pixelHeight > 0))
            return root.maxIntervalMs;
        return Pacing.redrawIntervalMs({
            motion: root.effectiveMotion,
            speed: priv.orbitSpeed,
            zoom: root.zoom,
            pitch: root.pitch,
            pixelWidth: root.pixelWidth,
            pixelHeight: root.pixelHeight,
            maxFps: root.maxFps,
            maxIntervalMs: root.maxIntervalMs,
            timeScale: priv.timeScale
        });
    }

    // The one place that sets the renderer inputs: shows the current instant, then
    // re-arms the single-shot timer (unless a boost drives the updates). lateMs is how
    // late the timer fired; the next wait is shortened by it (by at most half an
    // interval), so the redraws keep the computed rate on average.
    function update(lateMs) {
        if (!priv.started || root.paused)
            return;
        const t = root.now();
        priv.timeMs = t;
        priv.camera = {
            lat: root.placeLat,
            lon: root.cameraLon(t),
            zoom: root.zoom,
            pitch: root.pitch,
            heading: root.heading,
            tilt: root.tilt,
            fov: root.fov,
            shiftX: root.shiftX,
            shiftY: root.shiftY
        };
        root.frameRequested();
        priv.lastUpdateReal = Date.now();
        priv.updateCount += 1;
        if (root.debugFrameCounter)
            priv.updatesInPeriod += 1;
        priv.intervalMs = root.computeInterval();
        if (root.boosting) {
            redrawTimer.stop();
        } else {
            const late = lateMs > 0 ? Math.min(lateMs, priv.intervalMs / 2) : 0;
            root.armTimer(priv.intervalMs - late);
        }
    }

    // Whole milliseconds, rounded up so that the rate never exceeds maxFps on average.
    function armTimer(ms) {
        redrawTimer.interval = Math.max(1, Math.ceil(ms));
        priv.dueReal = Date.now() + redrawTimer.interval;
        redrawTimer.restart();
    }

    // Transition hook: one immediate redraw (coalesced: a posted call, not a timer) and,
    // for durationMs > 0, redraws driven by the vsync-paced FrameAnimation until the
    // transition ends; afterwards the single-shot timer takes over again.
    function boost(durationMs) {
        if (durationMs > 0 && !root.paused) {
            priv.boostUntilReal = Math.max(priv.boostUntilReal, Date.now() + durationMs);
            redrawTimer.stop();
        }
        Qt.callLater(root.update);
    }

    function resetOrbit() {
        priv.orbitOriginMs = root.now();
        priv.orbitBaseLon = root.placeLon;
    }

    onPausedChanged: {
        if (!priv.started)
            return;
        if (root.paused) {
            redrawTimer.stop();
            priv.boostUntilReal = 0;
        } else {
            root.update();
        }
    }

    onClockStartChanged: if (priv.started) { root.resetClock(); root.clockRebased(); root.boost(0); }
    onTimeScaleChanged: {
        if (!priv.started)
            return;
        // Re-base so that the clock continues from the current instant.
        priv.simStart = root.now();
        priv.realStart = Date.now();
        priv.timeScale = root.timeScale;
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
        priv.orbitSpeed = root.orbitSpeed;
        root.boost(0);
    }
    onEffectiveMotionChanged: if (priv.started) { if (root.effectiveMotion === "orbit") root.resetOrbit(); root.boost(0); }
    onPlaceLatChanged: if (priv.started) { root.resetOrbit(); root.boost(0); }
    onPlaceLonChanged: if (priv.started) { root.resetOrbit(); root.boost(0); }
    onZoomChanged: root.boost(0)
    onPitchChanged: root.boost(0)
    onHeadingChanged: root.boost(0)
    onTiltChanged: root.boost(0)
    onFovChanged: root.boost(0)
    onShiftXChanged: root.boost(0)
    onShiftYChanged: root.boost(0)
    onSunOffsetChanged: root.boost(0)
    onMaxFpsChanged: root.boost(0)
    onMaxIntervalMsChanged: root.boost(0)
    onPixelWidthChanged: root.boost(0)
    onPixelHeightChanged: root.boost(0)

    Component.onCompleted: {
        priv.timeScale = root.timeScale;
        priv.orbitSpeed = root.orbitSpeed;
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
        property var camera: null
        property real simStart: 0
        property real realStart: 0
        property real timeScale: 1
        property real orbitSpeed: 0
        property real orbitOriginMs: 0
        property real orbitBaseLon: 0
        property real intervalMs: 0
        property real lastUpdateReal: 0
        property real dueReal: 0
        property real boostUntilReal: 0
        property int updateCount: 0
        // Debug frame counter.
        property int framesInPeriod: 0
        property int updatesInPeriod: 0
        property real periodStartReal: 0
        property real framesPerMinute: 0
    }

    // The single-shot redraw timer, re-armed by every update.
    Timer {
        id: redrawTimer
        repeat: false
        onTriggered: root.update(Date.now() - priv.dueReal)
    }

    // Per-vsync redraws while a boost lasts, at most maxFps updates per second.
    FrameAnimation {
        id: boostAnimation
        running: root.boosting
        onTriggered: {
            const realNow = Date.now();
            if (realNow >= priv.boostUntilReal) {
                // The boost is over: the single-shot timer takes over from the last update.
                priv.boostUntilReal = 0;
                root.armTimer(priv.intervalMs - (realNow - priv.lastUpdateReal));
            } else if (realNow - priv.lastUpdateReal >= 1000 / root.maxFps - 4) {
                // Up to 4 ms early, so that vsync jitter does not skip a due update.
                root.update();
            }
        }
    }

    // --- Debug frame counter ----------------------------------------------------------

    function resetCounter() {
        priv.framesInPeriod = 0;
        priv.updatesInPeriod = 0;
        priv.periodStartReal = Date.now();
    }

    function logPeriod() {
        const elapsed = Math.max(1, Date.now() - priv.periodStartReal);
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
