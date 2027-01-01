// SPDX-License-Identifier: MIT
// The cloud map of one EarthView: the cloud mode (live, bundled, off), two hidden Images used as a double
// buffer, and the view's agent of the live-cloud hub (clouds.mjs sharedHub).
// A new map loads into the image not shown; once it is Image.Ready the view is asked for one update, and that
// update commits it (commit()): it becomes the shown map, which the globe's shader samples, and the old one is
// released. A change to off releases the map with the next commit in the same way, and going back to the mode shown
// before that commit cancels the change. So what is on screen, and cloudsOn and liveShown with it, change only with
// the scheduler's updates, never while the view is paused; the update of the resume shows a map that became ready
// and a mode chosen meanwhile. Every map is released at once when another body is to be shown (wanted), because that
// happens inside an update that needs the memory.
// The agent tells the hub which live map the view wants, whether it shows live clouds and whether it is paused, and
// shows the pictures the hub holds, decoded at the size the hub names: the picture of the 8192x4096 map at half its
// size in a view that wants the 4096x2048 one. A view that comes to want the 8192x4096 map keeps its picture of the
// smaller one while the hub holds only an older one of the larger. The same picture at another size is loaded and
// committed like a new map.
// It performs a request the hub decides on in a WorkerScript of its own
// (cloud-worker.mjs: the conditional GET and the packing), which exists until its picture has been taken or it has ended,
// also when the view has left live mode meanwhile; two single-shot timers serve the next check and the request's
// time limit, and neither runs while the view is paused or without live clouds. A picture is a string of several
// million characters: taking it from the worker and giving it to an Image are two steps, each right after a frame
// while the view draws in quick succession (afterFrame()), and nothing reads a live map's source back from an Image.
// Time comes only from the scheduler's now(). See docs/clouds.md and docs/pacing.md "Pause".
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import "clouds.mjs" as Clouds

Item {
    id: root

    // --- Inputs -----------------------------------------------------------------------

    // The view's redraw scheduler: its clock (now(), timeScale), paused, boosting, intervalMs and clockRebased.
    property RedrawScheduler redrawScheduler: null
    // Whether the Earth's maps are requested. Becoming false releases every map at once.
    property bool wanted: true
    // Cloud mode (clouds.mjs CLOUD_MODES); any other value acts as live.
    property string mode: Clouds.DEFAULT_CLOUD_MODE
    // The bundled cloud map: shown in bundled mode, and in live mode while no live map is held.
    property url bundledMap
    // Base URL of the live maps, and which of them the view wants (clouds.mjs liveResolution(); "" before the view's
    // first update: none).
    property string baseUrl: Clouds.LIVE_BASE_URL
    property string resolution: ""
    // Check offset within each window, ms (NaN = random), and the time limit of a request, real ms (NaN = clouds.mjs
    // GET_TIMEOUT_MS). Tests set them.
    property real checkOffsetMs: NaN
    property real requestTimeoutMs: NaN

    // --- Outputs ------------------------------------------------------------------------

    readonly property string effectiveMode: root.wanted ? Clouds.effectiveCloudMode(root.mode) : "off"
    readonly property string liveUrl: root.resolution !== "" ? Clouds.liveImageUrl(root.baseUrl, root.resolution) : ""
    // The Image holding the committed map (a never-loaded one while none is), and the other one, into which a new map
    // loads.
    readonly property Image front: priv.shown === 0 ? buffers.a : priv.shown === 1 ? buffers.b : noMap
    readonly property Image back: priv.shown === 0 ? buffers.b : buffers.a
    // True when the shader has a cloud map to sample.
    readonly property bool cloudsOn: priv.shown >= 0
    // True when the clouds of the current mode are complete (a map is shown, or mode off).
    readonly property bool ready: root.effectiveMode === "off" || priv.shown >= 0
    // Latched: true once ready has been true since the layer started, or since the owner last
    // released a hold (holdReady, releaseReady); false while held. A mode change alone never
    // clears it.
    readonly property bool readyOnce: priv.readyOnce
    // True when the map shown is a live one; false while the bundled map stands in.
    readonly property bool liveShown: priv.shownKind === "live"
    // The live map shown: { id, url, etag, packed, width, height, arrived } (the hub's picture without its text) and
    // decoded, the width it is decoded at; null otherwise.
    readonly property var shownPicture: priv.shownKind === "live" ? priv.shownInfo : null
    // Scheduler time of the last successful check of the live map shown, or, while none is, of the one asked for; NaN
    // before.
    readonly property real lastCheckMs: priv.lastCheckMs
    // Live clouds with the Earth, and not paused: only then does the view cause requests.
    readonly property bool active: priv.started && root.effectiveMode === "live" && root.redrawScheduler !== null
        && !root.redrawScheduler.paused
    readonly property bool checkTimerRunning: checkTimer.running
    readonly property bool requestTimerRunning: requestTimer.running

    // A new map is ready to be shown: the view asks for one update, which calls commit().
    signal shownChanged()

    // --- Images -------------------------------------------------------------------------

    // Never loaded: the shader's cloud map while none is committed.
    Image {
        id: noMap
        objectName: "cloudMapImageNone"
        visible: false
    }

    // The double buffer. A map loads outside the window (no visual parent), because a hidden Image in the window asks
    // the window for a frame when its picture arrives, which would draw while the view is paused; commit() moves the
    // image into the layer when it becomes the shown one, and out again when it is released. Through Qt Quick's
    // pixmap cache two views with the same map share one decoded picture.
    QtObject {
        id: buffers

        readonly property Image a: Image {
            objectName: "cloudMapImageA"
            visible: false
            mipmap: true
            smooth: true
            asynchronous: true
            cache: true
            onStatusChanged: root.imageStatusChanged(buffers.a)
        }

        readonly property Image b: Image {
            objectName: "cloudMapImageB"
            visible: false
            mipmap: true
            smooth: true
            asynchronous: true
            cache: true
            onStatusChanged: root.imageStatusChanged(buffers.b)
        }
    }

    // One request with its packing (cloud-worker.mjs). Destroying it frees the worker's buffers.
    Component {
        id: workerComponent

        WorkerScript {
            id: workerScript
            source: "cloud-worker.mjs"
            onReadyChanged: root.sendJob()
            onMessage: message => root.workerReplied(workerScript, message)
        }
    }

    // --- Timers ---------------------------------------------------------------------------

    // The hub's next deadline for this view; armed only while the view is active.
    Timer {
        id: checkTimer
        repeat: false
        onTriggered: Clouds.sharedHub.evaluate(root.now())
    }

    // The time limit of the request in flight, which this or another view performs; runs only while the hub has
    // given it to this view.
    Timer {
        id: requestTimer
        repeat: false
        onTriggered: Clouds.sharedHub.timedOut(priv.timerSeq, root.now())
    }

    QtObject {
        id: priv

        property bool started: false
        property bool readyOnce: false
        // The owner holds the latch (holdReady): readyOnce stays false until releaseReady.
        property bool readyHeld: false
        // The image shown (0: buffers.a, 1: buffers.b, -1: none), what it shows ("" for nothing, "bundled" or "live")
        // and its facts: { source } of the bundled map, shownPicture's of a live one.
        property int shown: -1
        property string shownKind: ""
        property var shownInfo: null
        // The map loading or loaded into the other image, not yet committed: { index, kind, info, picture (the hub's,
        // until its text has been given to the image), ready } or null.
        property var pending: null
        // The map shown is to be released at the next commit.
        property bool releasePending: false
        // The request this view performs: { seq, message, worker, sent, announced } or null.
        property var job: null
        // Steps that wait for a frame, or for the next turn of the event loop (afterFrame()).
        property var steps: []
        property int agentId: 0
        // The request whose time limit runs here.
        property int timerSeq: 0
        property real lastCheckMs: NaN
    }

    // The callbacks the hub calls (clouds.mjs createHub).
    readonly property var hubCallbacks: ({
            startGet: (seq, url, ifNoneMatch, known) => root.startJob(seq, url, ifNoneMatch, known),
            abortGet: seq => root.abortJob(seq),
            show: (picture, size) => root.showLive(picture, size),
            armRequestTimer: (seq, ms) => root.armRequestTimer(seq, ms),
            stopRequestTimer: () => requestTimer.stop(),
            armCheckTimer: deadline => root.armCheckTimer(deadline),
            changed: () => root.refreshState()
        })

    // --- Functions ----------------------------------------------------------------------

    function now() {
        return root.redrawScheduler.now();
    }

    // --- Steps after a frame ---

    // Updates follow each other quickly (a flight, a boost, an orbit) and clouds are on screen: what holds up the GUI
    // thread is seen least right after a frame.
    readonly property bool framesSoon: priv.shown >= 0 && root.redrawScheduler !== null && !root.redrawScheduler.paused
        && (root.redrawScheduler.boosting || root.redrawScheduler.intervalMs > 0 && root.redrawScheduler.intervalMs <= 100)
    onFramesSoonChanged: if (!root.framesSoon && priv.steps.length > 0) Qt.callLater(root.runSteps)

    Connections {
        target: root.framesSoon && priv.steps.length > 0 ? root.Window.window : null
        function onFrameSwapped() {
            root.runSteps();
        }
    }

    // Runs step after the window's next frame while frames follow each other quickly, otherwise in the next turn of
    // the event loop.
    function afterFrame(step) {
        priv.steps = priv.steps.concat([step]);
        if (!root.framesSoon)
            Qt.callLater(root.runSteps);
    }

    function runSteps() {
        const steps = priv.steps;
        priv.steps = [];
        for (const step of steps)
            step();
    }

    // --- Double buffer ---

    function imageAt(index) {
        return index === 0 ? buffers.a : buffers.b;
    }

    function imageStatusChanged(image) {
        const load = priv.pending;
        if (load === null || load.ready || load.picture !== null || image !== root.imageAt(load.index))
            return;
        if (image.status === Image.Ready) {
            load.ready = true;
            root.shownChanged();
        } else if (image.status === Image.Error) {
            priv.pending = null;
            image.source = "";
            if (load.kind === "bundled") {
                console.warn("CloudLayer: the bundled cloud map failed to load: " + load.info.source);
                return;
            }
            Clouds.sharedHub.undecodable(load.info.id, root.now());
            root.syncHub();
            root.standIn();
        }
    }

    // Reserves the image not shown for a new map, in place of one still loading.
    function begin(kind, info, picture) {
        root.dropPending();
        const load = { index: priv.shown === 0 ? 1 : 0, kind: kind, info: info, picture: picture, ready: false };
        priv.pending = load;
        return load;
    }

    // Loads source into the image reserved, decoded at the given size (undefined: its own), which is set first; the next
    // update after it is Ready commits it.
    function assign(load, source, size) {
        const image = root.imageAt(load.index);
        load.picture = null;
        image.sourceSize = size;
        image.source = source;
        // A cached picture can be Ready at once.
        if (priv.pending === load && image.status === Image.Ready)
            root.imageStatusChanged(image);
    }

    function dropPending() {
        const load = priv.pending;
        priv.pending = null;
        if (load !== null)
            root.imageAt(load.index).source = "";
    }

    // Called by the view in each scheduler update: commits a new map that is ready (releasing the old one) or releases
    // the shown map.
    function commit() {
        const load = priv.pending;
        if (load !== null && load.ready) {
            const old = priv.shown;
            priv.pending = null;
            priv.releasePending = false;
            root.imageAt(load.index).parent = root;
            priv.shownInfo = load.info;
            priv.shownKind = load.kind;
            priv.shown = load.index;
            if (old >= 0)
                root.releaseImage(old);
        } else if (priv.releasePending) {
            root.clearShown();
        }
    }

    function clearShown() {
        const old = priv.shown;
        priv.releasePending = false;
        priv.shown = -1;
        priv.shownKind = "";
        priv.shownInfo = null;
        if (old >= 0)
            root.releaseImage(old);
    }

    // Releases an image and takes it out of the window.
    function releaseImage(index) {
        const image = root.imageAt(index);
        image.source = "";
        image.parent = null;
    }

    // --- What is shown ---

    // The bundled map, unless it is shown or loading.
    function showBundled() {
        const source = root.bundledMap.toString();
        if (priv.pending !== null && priv.pending.kind === "bundled" && priv.pending.info.source === source)
            return;
        if (priv.shownKind === "bundled" && priv.shownInfo.source === source) {
            root.dropPending();
            return;
        }
        root.assign(root.begin("bundled", { source: source }, null), source, undefined);
    }

    // The bundled map stands in when there is no map at all.
    function standIn() {
        if (root.currentMode() !== "off" && priv.shown < 0 && priv.pending === null)
            root.showBundled();
    }

    // The hub's picture for this view, decoded at the given size, unless it is shown or loading at that size.
    function showLive(picture, size) {
        const same = info => info.id === picture.id && info.decoded === size.width;
        if (priv.pending !== null && priv.pending.kind === "live" && same(priv.pending.info))
            return;
        if (priv.shownKind === "live" && same(priv.shownInfo)) {
            root.dropPending();
            return;
        }
        const load = root.begin("live", {
            id: picture.id,
            url: picture.url,
            etag: picture.etag,
            packed: picture.packed,
            width: picture.width,
            height: picture.height,
            arrived: picture.arrived,
            decoded: size.width
        }, picture);
        root.afterFrame(() => {
            if (priv.pending === load)
                root.assign(load, load.picture.text, size.width < picture.width ? Qt.size(size.width, size.height) : undefined);
        });
    }

    // The mode in effect, from the inputs themselves: in the handler of a change the properties bound to them, live and
    // active among them, may still have their former values.
    function currentMode() {
        return root.wanted ? Clouds.effectiveCloudMode(root.mode) : "off";
    }

    // The mode's requests at once; its picture with the next commit, but for a body change.
    function applyMode() {
        if (!priv.started)
            return;
        const mode = root.currentMode();
        if (!root.wanted) {
            root.syncHub();
            root.dropPending();
            root.clearShown();
        } else if (mode === "off") {
            root.syncHub();
            root.dropPending();
            priv.releasePending = priv.shown >= 0;
        } else if (mode === "bundled") {
            root.syncHub();
            priv.releasePending = false;
            root.showBundled();
        } else {
            priv.releasePending = false;
            if (priv.pending !== null && priv.pending.kind === "bundled" && priv.shownKind === "live")
                root.dropPending();
            if (priv.agentId === 0)
                priv.agentId = Clouds.sharedHub.register(root.hubCallbacks);
            root.syncHub();
            root.standIn();
        }
    }

    // --- The hub ---

    // Tells the hub what the view wants and which live picture it shows or loads.
    function syncHub() {
        if (priv.agentId === 0)
            return;
        const t = root.requestTimeoutMs;
        const live = root.currentMode() === "live", active = live && !root.redrawScheduler.paused;
        const larger = Clouds.largerResolution(root.resolution), smaller = Clouds.smallerResolution(root.resolution);
        Clouds.sharedHub.update(priv.agentId, {
            url: root.liveUrl,
            larger: larger !== "" ? Clouds.liveImageUrl(root.baseUrl, larger) : "",
            smaller: smaller !== "" ? Clouds.liveImageUrl(root.baseUrl, smaller) : "",
            live: live,
            active: active,
            offsetMs: root.checkOffsetMs,
            timeoutMs: isFinite(t) && t > 0 ? t : Clouds.GET_TIMEOUT_MS,
            has: priv.pending !== null && priv.pending.kind === "live" ? priv.pending.info : priv.shownKind === "live" ? priv.shownInfo : null
        }, root.now());
        if (!active) {
            checkTimer.stop();
            requestTimer.stop();
        }
        root.refreshState();
    }

    // --- The request ---

    function startJob(seq, url, ifNoneMatch, known) {
        priv.job = {
            seq: seq,
            message: { seq: seq, url: url, ifNoneMatch: ifNoneMatch, known: known },
            worker: workerComponent.createObject(root),
            sent: false,
            announced: false
        };
        root.sendJob();
    }

    function sendJob() {
        const job = priv.job;
        if (job === null || job.sent || !job.worker.ready)
            return;
        job.sent = true;
        job.worker.sendMessage(job.message);
    }

    // The worker answers an abort; one that has not been given the request yet cannot.
    function abortJob(seq) {
        const job = priv.job;
        if (job === null || job.seq !== seq)
            return;
        if (job.sent)
            job.worker.sendMessage({ abort: seq });
        else
            root.endJob(job, { status: 0, etag: "", outcome: "aborted" });
    }

    function endJob(job, reply) {
        priv.job = null;
        job.worker.destroy();
        if (reply !== null)
            Clouds.sharedHub.getDone(job.seq, reply, root.now());
    }

    function workerReplied(worker, message) {
        const job = priv.job;
        if (job === null || worker !== job.worker || message.seq !== job.seq)
            return;
        if (message.text !== undefined) {
            root.endJob(job, null);
            Clouds.sharedHub.pictureDone(job.seq, message.text, root.now());
            return;
        }
        // A map held whole takes other graphics memory than a packed one, and one not used leaves older clouds on screen: the
        // journal says why, once per transferred file. An abort makes the worker repeat the reply of a picture that waits.
        if (message.reason !== "" && !job.announced)
            console.warn("CloudLayer: the live cloud map " + job.message.url + " cannot be packed and is "
                + (message.outcome === "whole" ? "held whole: " : "not used: ") + message.reason);
        if (message.outcome !== "packed" && message.outcome !== "whole") {
            root.endJob(job, message);
        } else if (!job.announced) {
            job.announced = true;
            Clouds.sharedHub.getDone(job.seq, message, root.now());
            root.afterFrame(() => {
                if (priv.job === job)
                    job.worker.sendMessage({ take: job.seq });
            });
        }
    }

    function armRequestTimer(seq, ms) {
        priv.timerSeq = seq;
        requestTimer.interval = Math.max(1, Math.ceil(ms));
        requestTimer.restart();
    }

    // Arms the check timer for the scheduler instant deadline, converted to real time.
    function armCheckTimer(deadline) {
        const scale = root.redrawScheduler ? root.redrawScheduler.timeScale : 0;
        if (!isFinite(deadline) || !(scale > 0)) {
            checkTimer.stop();
            return;
        }
        checkTimer.interval = Math.min(2147483647, Math.max(1, Math.ceil((deadline - root.now()) / scale)));
        checkTimer.restart();
    }

    function refreshState() {
        priv.lastCheckMs = Clouds.sharedHub.lastCheckMs(priv.agentId);
    }

    // --- Readiness and life ---

    function start() {
        priv.started = true;
        root.applyMode();
        if (root.ready && !priv.readyHeld)
            priv.readyOnce = true;
    }

    // Leaves the hub, which ends the request this view performs.
    function stop() {
        if (priv.agentId === 0)
            return;
        const id = priv.agentId;
        priv.agentId = 0;
        if (priv.job !== null && priv.job.sent)
            priv.job.worker.sendMessage({ abort: priv.job.seq });
        priv.job = null;
        requestTimer.stop();
        checkTimer.stop();
        Clouds.sharedHub.unregister(id, root.now());
    }

    // Restarts the readyOnce latch: holdReady clears it and keeps it clear (a mode change to off
    // makes ready true without latching it); releaseReady latches the current ready (once the layer
    // has started), and from then on ready latches it again. The owner releases the hold only after
    // the mode it wants has been applied, so ready then reflects that mode's cloud map.
    function holdReady() {
        priv.readyHeld = true;
        priv.readyOnce = false;
    }

    function releaseReady() {
        priv.readyHeld = false;
        if (root.ready && priv.started)
            priv.readyOnce = true;
    }

    onReadyChanged: if (root.ready && priv.started && !priv.readyHeld) priv.readyOnce = true
    onWantedChanged: root.applyMode()
    onEffectiveModeChanged: root.applyMode()
    onActiveChanged: root.syncHub()
    onLiveUrlChanged: root.syncHub()
    onBundledMapChanged: {
        if (!priv.started || root.effectiveMode === "off")
            return;
        // In live mode only while it stands in, or is about to.
        if (root.effectiveMode === "bundled" || priv.shownKind !== "live" && (priv.pending === null || priv.pending.kind === "bundled"))
            root.showBundled();
    }

    Connections {
        target: root.redrawScheduler
        function onClockRebased() {
            if (priv.agentId !== 0)
                Clouds.sharedHub.evaluate(root.now());
        }
    }

    // Starts after the scheduler has started its clock (its Component.onCompleted).
    Component.onCompleted: Qt.callLater(root.start)
    Component.onDestruction: root.stop()
}
