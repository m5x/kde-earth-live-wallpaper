// SPDX-License-Identifier: MIT
// The live image of the Sun for one EarthView: two hidden Images used as a double buffer (the shown
// one feeds the Sun's shader, a new image loads into the other one; once it is Image.Ready the view
// is asked for an update, and that update commits it (commit()): it becomes the shown image and the
// old one is released. So no frame is drawn from a half-loaded image, and what the shader samples
// changes only with the scheduler's updates, never while the view is paused), a
// hidden Canvas that reads the middle row of a new image to find the disc (sunimage.mjs discOfRow,
// upstream's limb rule), and the view's agent of the live-image state machine (sunimage.mjs
// sharedAgent): it reports what the view wants (the Sun shown with the live image on, and whether it
// is paused) and performs the requests the agent decides on: one GET with XMLHttpRequest whose bytes
// become a data: URL (no second request, nothing written to disk), the readback of the image's disc,
// and two single-shot timers (the next check, the request's time limit). Network failures, time-outs
// and images without a plausible disc are silent: the procedural Sun is shown (on the lock screen,
// whose greeter refuses non-local requests, and without a network). A local picture (localImage, a
// test input) goes through the same readback and swap without the agent. Nothing is held while
// nothing is wanted. Time comes only from the scheduler's now(). See docs/sun-image.md.
import QtQuick
import "sunimage.mjs" as SunImage

Item {
    id: layer

    // --- Inputs -----------------------------------------------------------------------

    // The view's redraw scheduler: its clock (now(), timeScale), paused and clockRebased.
    property RedrawScheduler redrawScheduler: null
    // The Sun is shown with the live image on (and no local picture set): the view takes part in the
    // live-image checks and shows the image held.
    property bool wanted: false
    // Minutes between checks (sunimage.mjs CHECK_INTERVALS_MIN; anything else acts as 30).
    property int intervalMin: SunImage.DEFAULT_CHECK_INTERVAL_MIN
    // The image's URL; tests point it at a loopback server.
    property string imageUrl: SunImage.IMAGE_URL
    // Check offset within each window, ms (NaN = the process's random fraction), and the request's
    // time limit, real ms (NaN = sunimage.mjs REQUEST_TIMEOUT_MS). Tests set them.
    property real checkOffsetMs: NaN
    property real requestTimeoutMs: NaN
    // A local picture of the Sun's disc (a test input; "" for none): read and shown like a live image,
    // without the agent.
    property url localImage: ""

    // --- Outputs ------------------------------------------------------------------------

    // The Image the shader samples (an empty one while none is shown), and the other one, into which
    // a new image loads.
    readonly property Image front: priv.shown === 0 ? buffers.a : priv.shown === 1 ? buffers.b : sunImageNone
    readonly property Image back: priv.shown === 0 ? buffers.b : buffers.a
    // The disc of the image shown ({ center: [u, v], radius, maxV, plausible, width, height });
    // sunimage.mjs NO_DISC (radius 0) while none is shown.
    readonly property var disc: priv.shown >= 0 && priv.shownDisc !== null ? priv.shownDisc : SunImage.NO_DISC
    // An image with a plausible disc is shown (live or local).
    readonly property bool imageShown: priv.shown >= 0 && layer.disc.plausible === true
    // The share of the shown picture's texture that the picture fills from the top: the texture is higher
    // than the picture (sunimage.mjs textureHeight), which keeps it out of Qt Quick's texture atlas.
    readonly property real pictureShare: priv.shown >= 0 && layer.front.sourceSize.height > 0
        ? layer.disc.height / layer.front.sourceSize.height : 1
    // A live image (not the local picture) is shown.
    readonly property bool liveShown: layer.imageShown && priv.shownKind === "live"
    // The local picture is set, no picture is shown yet, and it is neither loaded nor found unusable
    // yet (the view waits for it before it shows the Sun; a picture replacing a shown one is not
    // waited for).
    readonly property bool localPending: layer.localImage.toString() !== "" && priv.localState === "pending" && priv.shown < 0
    // Scheduler time of the last successful check of the image; NaN before.
    readonly property real lastCheckMs: priv.lastCheckMs
    // Joined and not paused: only then does the view take part in requests.
    readonly property bool active: priv.started && layer.wanted && layer.redrawScheduler !== null && !layer.redrawScheduler.paused
    readonly property bool checkTimerRunning: checkTimer.running
    readonly property bool requestTimerRunning: requestTimer.running

    // What is shown is to change (a new image is ready, or the image is to be released for the
    // procedural Sun), or the local picture was found unusable: the view asks for one update, which
    // calls commit().
    signal shownChanged()

    // --- Images and the readback canvas -------------------------------------------------------

    // Never loaded: the shader's sampler while no image is shown.
    Image {
        id: sunImageNone
        objectName: "sunImageNone"
        visible: false
    }

    // The double buffer. An image loads outside the window (no visual parent), because a hidden Image
    // in the window still asks the window for a frame when its picture arrives, which would draw while
    // the view is paused; commit() moves the image into the layer when it becomes the shown one, and
    // out again when it is released.
    QtObject {
        id: buffers

        readonly property Image a: Image {
            objectName: "sunImageA"
            visible: false
            mipmap: false
            smooth: true
            asynchronous: true
            cache: true
            onStatusChanged: layer.imageStatusChanged(buffers.a)
        }

        readonly property Image b: Image {
            objectName: "sunImageB"
            visible: false
            mipmap: false
            smooth: true
            asynchronous: true
            cache: true
            onStatusChanged: layer.imageStatusChanged(buffers.b)
        }
    }

    // Decodes a new image and hands its pixels to the limb rule (createImageData of the loaded URL);
    // holds the image only for that. Never drawn.
    Canvas {
        id: readback
        objectName: "sunImageReadback"
        width: 1
        height: 1
        visible: false
        renderTarget: Canvas.Image
        renderStrategy: Canvas.Immediate
        onImageLoaded: layer.readPending()
        onAvailableChanged: layer.readPending()
    }

    // --- Timers ---------------------------------------------------------------------------

    // The agent's next deadline for this view; armed only while the view is active.
    Timer {
        id: checkTimer
        repeat: false
        onTriggered: SunImage.sharedAgent.evaluate(layer.now())
    }

    // The time limit of the request this view owns; runs only while it is in flight.
    Timer {
        id: requestTimer
        repeat: false
        onTriggered: SunImage.sharedAgent.timedOut(priv.requestSeq, layer.now())
    }

    QtObject {
        id: priv

        property bool started: false
        // The image shown (0: buffers.a, 1: buffers.b, -1: none), what it shows ("live" or "local"),
        // the disc in it and for a live image the agent's version object.
        property int shown: -1
        property string shownKind: ""
        property var shownDisc: null
        property var shownVersion: null
        // The image loading or loaded into the other image, not yet committed:
        // { index, kind, disc, version, ready } or null.
        property var pending: null
        // The shown image is to be released at the next commit.
        property bool releasePending: false
        // The readback in progress: { url, done(ok, disc) } or null.
        property var reading: null
        // The local picture: "" (none), "pending", "shown" or "unusable".
        property string localState: ""
        property int agentId: 0
        property var xhr: null
        property int requestSeq: 0
        property real lastCheckMs: NaN
    }

    // The callbacks the agent calls (sunimage.mjs createAgent).
    readonly property var agentCallbacks: ({
            startGet: (seq, url, headers) => layer.startGet(seq, url, headers),
            abortGet: () => layer.abortOwnGet(),
            findDisc: (seq, dataUrl) => layer.readDisc(dataUrl, (ok, disc) => SunImage.sharedAgent.loadDone(seq, ok, disc, layer.now())),
            cancelFind: () => layer.cancelRead(),
            show: version => layer.showVersion(version),
            armRequestTimer: (seq, ms) => layer.armRequestTimer(seq, ms),
            stopRequestTimer: () => requestTimer.stop(),
            armCheckTimer: deadline => layer.armCheckTimer(deadline),
            changed: () => layer.refreshState()
        })

    // --- Functions ----------------------------------------------------------------------

    function now() {
        return layer.redrawScheduler.now();
    }

    // --- Double buffer ---

    function imageAt(index) {
        return index === 0 ? buffers.a : buffers.b;
    }

    function imageStatusChanged(image) {
        const load = priv.pending;
        if (load === null || load.ready || image !== layer.imageAt(load.index))
            return;
        if (image.status === Image.Ready) {
            load.ready = true;
            if (load.kind === "local")
                priv.localState = "ready";
            layer.shownChanged();
        } else if (image.status === Image.Error) {
            priv.pending = null;
            image.source = "";
            if (load.kind === "local") {
                priv.localState = "unusable";
                layer.shownChanged();
            }
        }
    }

    // Loads the picture at source into the image not shown, padded below to the height of its texture
    // (sunimage.mjs textureHeight): a JPEG data: URL by its header (tallPictureUrl), other formats by a
    // clip rectangle higher than the picture. The next update after it is Ready commits it.
    function loadPending(load, source) {
        load.index = priv.shown === 0 ? 1 : 0;
        load.ready = false;
        priv.pending = load;
        const image = layer.imageAt(load.index);
        const height = SunImage.textureHeight(load.disc.width, load.disc.height);
        image.sourceClipRect = Qt.rect(0, 0, load.disc.width, height);
        image.source = SunImage.tallPictureUrl(source, height);
        // A cached image can be Ready at once.
        if (priv.pending === load && image.status === Image.Ready)
            layer.imageStatusChanged(image);
    }

    function dropPending() {
        const load = priv.pending;
        priv.pending = null;
        if (load !== null)
            layer.imageAt(load.index).source = "";
    }

    // Releases what is shown and loading: the procedural Sun is shown from the next update on.
    function clearImages() {
        layer.dropPending();
        if (priv.shown >= 0 && !priv.releasePending) {
            priv.releasePending = true;
            layer.shownChanged();
        }
    }

    // Called by the view in each scheduler update, before it reads disc: shows a new image that is
    // ready (releasing the old one) or releases the shown image for the procedural Sun.
    function commit() {
        const load = priv.pending;
        if (load !== null && load.ready) {
            const old = priv.shown;
            priv.pending = null;
            priv.releasePending = false;
            priv.shownKind = load.kind;
            priv.shownDisc = load.disc;
            priv.shownVersion = load.version;
            layer.imageAt(load.index).parent = layer;
            priv.shown = load.index;
            if (old >= 0 && old !== load.index)
                layer.releaseImage(old);
        } else if (priv.releasePending) {
            priv.releasePending = false;
            const old = priv.shown;
            priv.shown = -1;
            priv.shownKind = "";
            priv.shownDisc = null;
            priv.shownVersion = null;
            if (old >= 0)
                layer.releaseImage(old);
        }
    }

    // Releases an image and takes it out of the window.
    function releaseImage(index) {
        const image = layer.imageAt(index);
        image.source = "";
        image.parent = null;
    }

    // The agent's version to show ({ dataUrl, disc }), or null for the procedural Sun.
    function showVersion(version) {
        if (version === null) {
            if (priv.shownKind === "live" || (priv.pending !== null && priv.pending.kind === "live"))
                layer.clearImages();
            return;
        }
        if (priv.pending !== null && priv.pending.version === version)
            return;
        if (priv.shownVersion === version && !priv.releasePending) {
            layer.dropPending();
            return;
        }
        layer.loadPending({ kind: "live", disc: version.disc, version: version }, version.dataUrl);
    }

    // --- Readback of the disc ---

    // Reads the disc of the image at url (a data: URL or a local file) with the canvas; done(ok, disc)
    // follows, ok false when the image does not decode or cannot be read (no window).
    function readDisc(url, done) {
        layer.cancelRead();
        priv.reading = { url: url, done: done, loading: false };
        layer.readPending();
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
            layer.finishRead(r, false, null);
        } else if (readback.isImageLoaded(r.url)) {
            const ctx = readback.getContext("2d");
            const data = ctx ? ctx.createImageData(r.url) : null;
            if (!data || !(data.width > 0) || !(data.height > 0)) {
                layer.finishRead(r, false, null);
                return;
            }
            const w = data.width, h = data.height;
            const offset = (h >> 1) * w * 4;
            const row = new Array(w * 4);
            for (let i = 0; i < w * 4; i++)
                row[i] = data.data[offset + i];
            layer.finishRead(r, true, SunImage.discOfRow(row, w, h));
        }
    }

    function finishRead(r, ok, disc) {
        if (priv.reading !== r)
            return;
        priv.reading = null;
        readback.unloadImage(r.url);
        r.done(ok, disc);
    }

    // --- The local picture ---

    function applyLocal() {
        if (!priv.started)
            return;
        const url = layer.localImage.toString();
        // A new local picture replaces the shown one only once it is ready (no procedural frame
        // between); a picture still being read or loaded is dropped.
        layer.cancelRead();
        if (priv.pending !== null && priv.pending.kind === "local")
            layer.dropPending();
        if (url === "") {
            priv.localState = "";
            if (priv.shownKind === "local")
                layer.clearImages();
            return;
        }
        priv.localState = "pending";
        layer.readDisc(url, (ok, disc) => {
            if (ok && disc.plausible) {
                layer.loadPending({ kind: "local", disc: disc, version: null }, url);
            } else {
                priv.localState = "unusable";
                if (priv.shownKind === "local")
                    layer.clearImages();
                else
                    layer.shownChanged();
            }
        });
    }

    // --- Requests ---

    function syncAgent() {
        if (priv.agentId === 0)
            return;
        const t = layer.requestTimeoutMs;
        SunImage.sharedAgent.update(priv.agentId, {
            url: layer.imageUrl,
            joined: priv.started && layer.wanted,
            active: layer.active,
            intervalMin: layer.intervalMin,
            offsetMs: layer.checkOffsetMs,
            timeoutMs: isFinite(t) && t > 0 ? t : SunImage.REQUEST_TIMEOUT_MS
        }, layer.now());
        if (!layer.active) {
            checkTimer.stop();
            requestTimer.stop();
        }
        layer.refreshState();
    }

    function startGet(seq, url, headers) {
        layer.abortOwnGet();
        const xhr = new XMLHttpRequest();
        priv.xhr = xhr;
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE || priv.xhr !== xhr)
                return;
            priv.xhr = null;
            const status = xhr.status;
            let response = null;
            if (status === 200) {
                const body = xhr.response;
                response = {
                    bytes: body ? new Uint8Array(body) : null,
                    contentLength: xhr.getResponseHeader("Content-Length") || "",
                    etag: xhr.getResponseHeader("ETag") || "",
                    lastModified: xhr.getResponseHeader("Last-Modified") || ""
                };
            }
            SunImage.sharedAgent.getDone(seq, status, response, layer.now());
        };
        xhr.open("GET", url);
        xhr.responseType = "arraybuffer";
        for (const name in headers)
            xhr.setRequestHeader(name, headers[name]);
        xhr.send();
    }

    function abortOwnGet() {
        const xhr = priv.xhr;
        priv.xhr = null;
        if (xhr)
            xhr.abort();
    }

    function armRequestTimer(seq, ms) {
        priv.requestSeq = seq;
        requestTimer.interval = Math.max(1, Math.ceil(ms));
        requestTimer.restart();
    }

    // Arms the check timer for the scheduler instant deadline, converted to real time.
    function armCheckTimer(deadline) {
        const scale = layer.redrawScheduler ? layer.redrawScheduler.timeScale : 0;
        if (!layer.active || !isFinite(deadline) || !(scale > 0)) {
            checkTimer.stop();
            return;
        }
        checkTimer.interval = Math.min(2147483647, Math.max(1, Math.ceil((deadline - layer.now()) / scale)));
        checkTimer.restart();
    }

    function refreshState() {
        priv.lastCheckMs = SunImage.sharedAgent.lastSuccessMs(layer.imageUrl);
    }

    function start() {
        priv.started = true;
        priv.agentId = SunImage.sharedAgent.register(layer.agentCallbacks);
        layer.applyLocal();
        layer.syncAgent();
    }

    function stop() {
        if (priv.agentId === 0)
            return;
        const id = priv.agentId;
        priv.agentId = 0;
        layer.abortOwnGet();
        layer.cancelRead();
        requestTimer.stop();
        checkTimer.stop();
        SunImage.sharedAgent.unregister(id, layer.now());
    }

    onActiveChanged: layer.syncAgent()
    onWantedChanged: layer.syncAgent()
    onIntervalMinChanged: layer.syncAgent()
    onImageUrlChanged: { layer.syncAgent(); layer.refreshState(); }
    onLocalImageChanged: layer.applyLocal()

    Connections {
        target: layer.redrawScheduler
        function onClockRebased() {
            if (priv.agentId !== 0)
                SunImage.sharedAgent.evaluate(layer.now());
        }
    }

    // Starts after the scheduler has started its clock (its Component.onCompleted).
    Component.onCompleted: Qt.callLater(layer.start)
    Component.onDestruction: layer.stop()
}
