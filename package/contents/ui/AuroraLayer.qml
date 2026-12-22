// SPDX-License-Identifier: MIT
// The aurora forecast for one EarthView: the picture of NOAA's OVATION grid (aurora.mjs: the grid and
// the ridge of both ovals in one 4096 × 19 picture, wide enough to stay out of Qt Quick's texture
// atlas) held in two hidden Images used as a double buffer.
// A new picture loads into the image not shown; once it is Image.Ready the view is asked for one
// update, and that update commits it (commit()): it becomes the shown picture and the old one is
// released. So what the shader is to sample changes only with the scheduler's updates, never while
// the view is paused, and a picture that became ready while paused is committed by the resume's
// update. The layer is the view's agent of the forecast's state machine (aurora.mjs sharedAgent): it
// reports what the view wants (the Earth's maps requested with the auroras on, and whether it is
// paused) and performs the requests the agent decides on in a WorkerScript (aurora-worker.mjs: the GET,
// the parsing and the encoding run off the GUI thread; the layer receives the picture as a data: URL
// with its cap bound, Observation Time and Forecast Time), with two single-shot timers (the next check,
// the request's time limit). The WorkerScript exists only while the view wants the forecast; the view
// joins the agent once it is ready, so no request reaches a worker that cannot answer it. A request nobody active wants any more (pause, leave, destruction) is
// aborted. Network failures and time-outs are silent: no grid is shown (on the lock screen, whose
// greeter refuses non-local requests, and without a network). A local picture (localImage, a test
// input) replaces the agent: its cap bound is read back from its grid with a hidden Canvas, it
// has no Observation or Forecast Time and is never stale. Nothing is held while nothing is wanted.
// The view's globe shader samples the committed picture (docs/renderer.md "Auroras"). Time comes only
// from the scheduler's now(). See docs/aurora-data.md.
pragma ComponentBehavior: Bound

import QtQuick
import "aurora.mjs" as Aurora

Item {
    id: root

    // --- Inputs -----------------------------------------------------------------------

    // The view's redraw scheduler: its clock (now(), timeScale), paused and clockRebased.
    property RedrawScheduler redrawScheduler: null
    // The Earth's maps are requested with the auroras on: the view takes part in the forecast's checks
    // and shows the grid held (unless a local picture is set).
    property bool wanted: false
    // The forecast's URL; tests point it at a loopback server.
    property string url: Aurora.OVATION_URL
    // Check offset within each window, ms (NaN = the process's random fraction), and the request's
    // time limit, real ms (NaN = aurora.mjs REQUEST_TIMEOUT_MS). Tests set them.
    property real checkOffsetMs: NaN
    property real requestTimeoutMs: NaN
    // A local grid picture (a test input; "" for none): read and shown without the agent and without
    // staleness. While it is set the forecast is not requested.
    property url localImage: ""

    // --- Outputs ------------------------------------------------------------------------

    // The Image holding the committed picture (a never-loaded one while none is committed), and the
    // other one, into which a new picture loads.
    readonly property Image front: priv.shown === 0 ? buffers.a : priv.shown === 1 ? buffers.b : auroraImageNone
    readonly property Image back: priv.shown === 0 ? buffers.b : buffers.a
    // A grid is committed (live or local).
    readonly property bool gridShown: priv.shown >= 0
    // The committed grid's cap bound (aurora.mjs capCos: −2 when no cell reaches 4 %); NaN while none.
    readonly property real capBound: priv.shown >= 0 ? priv.shownInfo.capCos : NaN
    // The committed grid's Observation and Forecast Time, ms since the Unix epoch; NaN while none and
    // for a local picture.
    readonly property real observationMs: priv.shown >= 0 ? priv.shownInfo.observationMs : NaN
    readonly property real forecastMs: priv.shown >= 0 ? priv.shownInfo.forecastMs : NaN
    // The committed picture's URL (a data: URL, or the local picture's); "" while none.
    readonly property url source: priv.shown >= 0 ? priv.shownInfo.source : ""
    // The number of pictures committed.
    readonly property int commits: priv.commits
    // Scheduler time of the last successful check of the forecast; NaN before.
    readonly property real lastCheckMs: priv.lastCheckMs
    // Joined (wanted, no local picture, the worker ready) and not paused: only then does the view take
    // part in requests.
    readonly property bool active: priv.started && root.wanted && root.localImage.toString() === "" && priv.workerReady
        && root.redrawScheduler !== null && !root.redrawScheduler.paused
    readonly property bool checkTimerRunning: checkTimer.running
    readonly property bool requestTimerRunning: requestTimer.running

    // What is committed is to change (a new picture is ready, or the grid is to be released): the view
    // asks for one update, which calls commit().
    signal shownChanged()

    // --- Images, the readback canvas and the worker ----------------------------------------------

    // Never loaded: the grid's Image while none is committed.
    Image {
        id: auroraImageNone
        objectName: "auroraImageNone"
        visible: false
    }

    // The double buffer. A picture loads outside the window (no visual parent), because a hidden Image
    // in the window still asks the window for a frame when its picture arrives, which would draw while
    // the view is paused; commit() moves the image into the layer when it becomes the shown one, and
    // out again when it is released. The pictures load without Qt Quick's pixmap cache, so a released
    // picture is freed at once and its texture with the window's next frame after the commit's.
    QtObject {
        id: buffers

        readonly property Image a: Image {
            objectName: "auroraImageA"
            visible: false
            mipmap: false
            smooth: true
            asynchronous: true
            cache: false
            onStatusChanged: root.imageStatusChanged(buffers.a)
        }

        readonly property Image b: Image {
            objectName: "auroraImageB"
            visible: false
            mipmap: false
            smooth: true
            asynchronous: true
            cache: false
            onStatusChanged: root.imageStatusChanged(buffers.b)
        }
    }

    // Decodes a local picture once and hands its grid to the cap bound (createImageData of the
    // loaded URL); holds the picture only for that. Never drawn.
    Canvas {
        id: readback
        objectName: "auroraReadback"
        width: 1
        height: 1
        visible: false
        renderTarget: Canvas.Image
        renderStrategy: Canvas.Immediate
        onImageLoaded: root.readPending()
        onAvailableChanged: root.readPending()
    }

    // The request, the parsing and the encoding (aurora-worker.mjs), one request at a time; created
    // while the view wants the forecast (createWorker), destroyed when it leaves. A reply that is not
    // from the current worker or for the layer's current request, or that arrives after stop(), is
    // ignored.
    Component {
        id: workerComponent

        WorkerScript {
            id: workerScript
            source: "aurora-worker.mjs"
            onReadyChanged: root.workerReadyChanged(workerScript)
            onMessage: message => root.getReplied(workerScript, message)
        }
    }

    // --- Timers ---------------------------------------------------------------------------

    // The agent's next deadline for this view (a check, a retry or the staleness instant); armed only
    // while the view is active and the clock runs.
    Timer {
        id: checkTimer
        repeat: false
        onTriggered: Aurora.sharedAgent.evaluate(root.now())
    }

    // The time limit of the request this view owns; runs only while it is in flight.
    Timer {
        id: requestTimer
        repeat: false
        onTriggered: Aurora.sharedAgent.timedOut(priv.timerSeq, root.now())
    }

    QtObject {
        id: priv

        // The layer has started (after the scheduler: it has registered with the agent) and stopped.
        property bool started: false
        property bool stopped: false
        // The WorkerScript (null while the forecast is not wanted) and whether it is ready.
        property var worker: null
        property bool workerReady: false
        // The image shown (0: buffers.a, 1: buffers.b, -1: none), what it shows ("live" or "local"),
        // its facts { capCos, observationMs, forecastMs, source } and for a live picture the agent's
        // version object.
        property int shown: -1
        property string shownKind: ""
        property var shownInfo: null
        property var shownVersion: null
        // The picture loading or loaded into the other image, not yet committed:
        // { index, kind, info, version, ready } or null.
        property var pending: null
        // The shown picture is to be released at the next commit.
        property bool releasePending: false
        // The readback in progress: { url, done(ok, capCos), loading } or null.
        property var reading: null
        property int commits: 0
        property int agentId: 0
        // The sequence id of the request this view's worker runs (0: none), and of the request whose
        // time limit runs.
        property int requestSeq: 0
        property int timerSeq: 0
        property real lastCheckMs: NaN
    }

    // The callbacks the agent calls (aurora.mjs createAgent).
    readonly property var agentCallbacks: ({
            startGet: (seq, url, headers) => root.startGet(seq, url, headers),
            abortGet: () => root.abortOwnGet(),
            show: version => root.showVersion(version),
            armRequestTimer: (seq, ms) => root.armRequestTimer(seq, ms),
            stopRequestTimer: () => requestTimer.stop(),
            armCheckTimer: deadline => root.armCheckTimer(deadline),
            changed: () => root.refreshState()
        })

    // --- Functions ----------------------------------------------------------------------

    function now() {
        return root.redrawScheduler.now();
    }

    // --- Double buffer ---

    function imageAt(index) {
        return index === 0 ? buffers.a : buffers.b;
    }

    function imageStatusChanged(image) {
        const load = priv.pending;
        if (load === null || load.ready || image !== root.imageAt(load.index))
            return;
        if (image.status === Image.Ready) {
            load.ready = true;
            root.shownChanged();
        } else if (image.status === Image.Error) {
            priv.pending = null;
            image.source = "";
            if (load.kind === "local" && priv.shownKind === "local")
                root.clearImages();
        }
    }

    // Loads source into the image not shown; the next update after it is Ready commits it.
    function loadPending(load, source) {
        load.index = priv.shown === 0 ? 1 : 0;
        load.ready = false;
        priv.pending = load;
        const image = root.imageAt(load.index);
        image.source = source;
        // An uncommitted picture of the same URL (a new forecast with the same grid) stays Ready, with
        // no status change.
        if (priv.pending === load && image.status === Image.Ready)
            root.imageStatusChanged(image);
    }

    function dropPending() {
        const load = priv.pending;
        priv.pending = null;
        if (load !== null)
            root.imageAt(load.index).source = "";
    }

    // Releases what is shown and loading: no grid from the next update on.
    function clearImages() {
        root.dropPending();
        if (priv.shown >= 0 && !priv.releasePending) {
            priv.releasePending = true;
            root.shownChanged();
        }
    }

    // Called by the view in each scheduler update: commits a new picture that is ready (releasing the
    // old one) or releases the shown picture.
    function commit() {
        const load = priv.pending;
        if (load !== null && load.ready) {
            const old = priv.shown;
            priv.pending = null;
            priv.releasePending = false;
            priv.shownKind = load.kind;
            priv.shownInfo = load.info;
            priv.shownVersion = load.version;
            root.imageAt(load.index).parent = root;
            priv.shown = load.index;
            priv.commits += 1;
            if (old >= 0 && old !== load.index)
                root.releaseImage(old);
        } else if (priv.releasePending) {
            priv.releasePending = false;
            const old = priv.shown;
            priv.shown = -1;
            priv.shownKind = "";
            priv.shownInfo = null;
            priv.shownVersion = null;
            if (old >= 0)
                root.releaseImage(old);
        }
    }

    // Releases an image and takes it out of the window.
    function releaseImage(index) {
        const image = root.imageAt(index);
        image.source = "";
        image.parent = null;
    }

    // The agent's version to show ({ url, observationMs, forecastMs, capCos, max }), or null for no
    // grid (stale, released, or the view left).
    function showVersion(version) {
        if (version === null) {
            if (priv.shownKind === "live" || (priv.pending !== null && priv.pending.kind === "live"))
                root.clearImages();
            return;
        }
        if (priv.pending !== null && priv.pending.version === version)
            return;
        if (priv.shownVersion === version && !priv.releasePending) {
            root.dropPending();
            return;
        }
        root.loadPending({
            kind: "live",
            version: version,
            info: {
                capCos: version.capCos,
                observationMs: version.observationMs,
                forecastMs: version.forecastMs,
                source: version.url
            }
        }, version.url);
    }

    // --- Readback of a local picture ---

    // Reads the grid rows of the picture at url with the canvas; done(ok, capCos) follows, ok false
    // when the picture does not decode, is not 4096 × 19 or cannot be read (no window).
    function readGrid(url, done) {
        root.cancelRead();
        priv.reading = { url: url, done: done, loading: false };
        root.readPending();
    }

    function cancelRead() {
        const r = priv.reading;
        priv.reading = null;
        if (r !== null && r.loading)
            readback.unloadImage(r.url);
    }

    function readPending() {
        const r = priv.reading;
        if (r === null || !readback.available)
            return;
        if (!r.loading) {
            r.loading = true;
            readback.loadImage(r.url);
        }
        // loadImage emits imageLoaded only when the load is asynchronous.
        if (readback.isImageError(r.url)) {
            root.finishRead(r, false, NaN);
        } else if (readback.isImageLoaded(r.url)) {
            const ctx = readback.getContext("2d");
            const data = ctx ? ctx.createImageData(r.url) : null;
            if (!data || data.width !== Aurora.TEX_W || data.height !== Aurora.TEX_H) {
                root.finishRead(r, false, NaN);
                return;
            }
            root.finishRead(r, true, Aurora.capCosOfGrid(Aurora.gridOfPicture(data.data)));
        }
    }

    function finishRead(r, ok, capCos) {
        if (priv.reading !== r)
            return;
        priv.reading = null;
        readback.unloadImage(r.url);
        r.done(ok, capCos);
    }

    // --- The local picture ---

    function applyLocal() {
        if (!priv.started)
            return;
        const url = root.localImage.toString();
        // A new local picture replaces the shown one only once it is ready; a picture still being
        // read or loaded is dropped.
        root.cancelRead();
        if (priv.pending !== null && priv.pending.kind === "local")
            root.dropPending();
        if (url === "") {
            if (priv.shownKind === "local")
                root.clearImages();
            return;
        }
        root.readGrid(url, (ok, capCos) => {
            if (ok) {
                root.loadPending({
                    kind: "local",
                    version: null,
                    info: { capCos: capCos, observationMs: NaN, forecastMs: NaN, source: url }
                }, url);
            } else if (priv.shownKind === "local") {
                root.clearImages();
            }
        });
    }

    // --- Requests ---

    // Reports what the view wants to the agent: joined while the forecast is wanted (no local picture)
    // and the worker is ready, active while joined and not paused. Creates the worker when the forecast
    // becomes wanted, and destroys it after the agent has been told that the view left (which aborts
    // the view's request).
    function syncAgent() {
        if (priv.agentId === 0)
            return;
        const wanted = priv.started && root.wanted && root.localImage.toString() === "";
        if (wanted && priv.worker === null)
            root.createWorker();
        const t = root.requestTimeoutMs;
        Aurora.sharedAgent.update(priv.agentId, {
            url: root.url,
            joined: wanted && priv.workerReady,
            active: root.active,
            offsetMs: root.checkOffsetMs,
            timeoutMs: isFinite(t) && t > 0 ? t : Aurora.REQUEST_TIMEOUT_MS
        }, root.now());
        if (!root.active) {
            checkTimer.stop();
            requestTimer.stop();
        }
        if (!wanted && priv.worker !== null)
            root.releaseWorker();
        root.refreshState();
    }

    function createWorker() {
        priv.worker = workerComponent.createObject(root);
        if (priv.worker.ready)
            root.workerReadyChanged(priv.worker);
    }

    function workerReadyChanged(worker) {
        if (worker !== priv.worker || priv.workerReady === worker.ready)
            return;
        priv.workerReady = worker.ready;
        root.syncAgent();
    }

    function releaseWorker() {
        const worker = priv.worker;
        priv.worker = null;
        priv.requestSeq = 0;
        priv.workerReady = false;
        worker.destroy();
    }

    // Sends the agent's GET to the worker; its reply reports getDone.
    function startGet(seq, url, headers) {
        root.abortOwnGet();
        priv.requestSeq = seq;
        priv.worker.sendMessage({ seq: seq, url: url, headers: headers });
    }

    function getReplied(worker, message) {
        if (priv.stopped || worker !== priv.worker || priv.requestSeq === 0 || message.seq !== priv.requestSeq)
            return;
        priv.requestSeq = 0;
        Aurora.sharedAgent.getDone(message.seq, message.status, {
            texture: message.texture,
            etag: message.etag,
            lastModified: message.lastModified
        }, root.now());
    }

    function abortOwnGet() {
        const seq = priv.requestSeq;
        priv.requestSeq = 0;
        if (seq !== 0 && priv.worker !== null)
            priv.worker.sendMessage({ abort: seq });
    }

    function armRequestTimer(seq, ms) {
        priv.timerSeq = seq;
        requestTimer.interval = Math.max(1, Math.ceil(ms));
        requestTimer.restart();
    }

    // Arms the check timer for the scheduler instant deadline, converted to real time; stops it with
    // a frozen clock.
    function armCheckTimer(deadline) {
        const scale = root.redrawScheduler ? root.redrawScheduler.timeScale : 0;
        if (!root.active || !isFinite(deadline) || !(scale > 0)) {
            checkTimer.stop();
            return;
        }
        checkTimer.interval = Math.min(2147483647, Math.max(1, Math.ceil((deadline - root.now()) / scale)));
        checkTimer.restart();
    }

    function refreshState() {
        priv.lastCheckMs = Aurora.sharedAgent.lastSuccessMs(root.url);
    }

    function start() {
        if (priv.stopped)
            return;
        priv.started = true;
        priv.agentId = Aurora.sharedAgent.register(root.agentCallbacks);
        root.applyLocal();
        root.syncAgent();
    }

    function stop() {
        priv.stopped = true;
        if (priv.agentId === 0)
            return;
        const id = priv.agentId;
        priv.agentId = 0;
        root.abortOwnGet();
        root.cancelRead();
        requestTimer.stop();
        checkTimer.stop();
        Aurora.sharedAgent.unregister(id, root.now());
    }

    onActiveChanged: root.syncAgent()
    onWantedChanged: root.syncAgent()
    onUrlChanged: { root.syncAgent(); root.refreshState(); }
    onLocalImageChanged: { root.applyLocal(); root.syncAgent(); }

    Connections {
        target: root.redrawScheduler
        function onClockRebased() {
            if (priv.agentId !== 0)
                Aurora.sharedAgent.evaluate(root.now());
        }
    }

    // Starts after the scheduler has started its clock (its Component.onCompleted).
    Component.onCompleted: Qt.callLater(root.start)
    Component.onDestruction: root.stop()
}
