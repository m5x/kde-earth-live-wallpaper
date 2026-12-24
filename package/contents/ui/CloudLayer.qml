// SPDX-License-Identifier: MIT
// The cloud map of one EarthView: the cloud mode (live, bundled, off), two hidden Images used
// as a double buffer (the front one feeds the shader, a new map loads into the back one and
// they swap once it is Image.Ready, so no frame is drawn without clouds; the old map is then
// released), and the view's agent of the live-cloud hub (clouds.mjs sharedHub): it reports
// what the view wants (the live map for its zoom, whether it is in live mode and not paused)
// and performs the requests the hub decides on: HEAD requests with XMLHttpRequest, map loads
// through the back Image, and two single-shot timers (the next check, the request's time
// limit). An owner that may not hold the close views' 4096x2048 map (closeMapAllowed) gets it
// released at once. No check, request or timer runs while the view is paused or in bundled or off
// mode. The bundled map still loads while the view is paused: it is swapped in as soon as it is ready
// and the window draws a frame with it, without a scheduler update; a change to off clears the clouds at
// once in the same way. Time comes only from the scheduler's now(). See docs/clouds.md and docs/pacing.md
// "Pause".
import QtQuick
import "clouds.mjs" as Clouds

Item {
    id: layer

    // --- Inputs -----------------------------------------------------------------------

    // The view's redraw scheduler: its clock (now(), timeScale), paused and clockRebased.
    property RedrawScheduler redrawScheduler: null
    // Cloud mode (clouds.mjs CLOUD_MODES); any other value acts as live.
    property string mode: Clouds.DEFAULT_CLOUD_MODE
    // The bundled cloud map: shown in bundled mode, and in live mode while no live map is held.
    property url bundledMap
    // Base URL of the live maps, and the view's zoom, which selects the resolution.
    property string baseUrl: Clouds.LIVE_BASE_URL
    property real zoom: 1
    // Whether the live map of close views may be held. Becoming false releases one that is held or
    // loading at once: the globe has no clouds until the bundled map, shown in its place, is ready. The
    // owner first sets a zoom that is not close, or the released map would be asked for again.
    property bool closeMapAllowed: true
    // Check offset within each window, ms (NaN = random), and the time limit of both request
    // kinds, real ms (NaN = clouds.mjs HEAD_TIMEOUT_MS and GET_TIMEOUT_MS). Tests set them.
    property real checkOffsetMs: NaN
    property real requestTimeoutMs: NaN

    // --- Outputs ------------------------------------------------------------------------

    readonly property string effectiveMode: Clouds.effectiveCloudMode(layer.mode)
    readonly property string liveUrl: Clouds.liveImageUrl(layer.baseUrl, Clouds.liveResolutionForZoom(layer.zoom))
    // The Image the shader samples, and the one a new map loads into.
    readonly property Image front: priv.front === 0 ? imageA : imageB
    readonly property Image back: priv.front === 0 ? imageB : imageA
    // True when the shader has a cloud map to sample.
    readonly property bool cloudsOn: layer.effectiveMode !== "off" && layer.front.status === Image.Ready
    // True when the clouds of the current mode are complete (a map is shown, or mode off).
    readonly property bool ready: layer.effectiveMode === "off" || layer.front.status === Image.Ready
    // Latched: true once ready has been true since the layer started, or since the owner last
    // released a hold (holdReady, releaseReady); false while held. A mode change alone never
    // clears it.
    readonly property bool readyOnce: priv.readyOnce
    // True when a live map is shown (live mode); false while the bundled map stands in.
    readonly property bool liveShown: layer.effectiveMode === "live" && priv.frontKind === "live"
    // True while one of the two images holds or loads the live map of close views.
    readonly property bool closeMapHeld: priv.frontKind === "live" && layer.isCloseMap(priv.frontUrl)
        || priv.backLoad !== null && priv.backLoad.kind === "live" && layer.isCloseMap(priv.backLoad.url)
    // Scheduler time of the last successful check of the view's live map; NaN before.
    readonly property real lastCheckMs: priv.lastCheckMs
    // Live mode and not paused: only then does the view take part in live-cloud checks.
    readonly property bool active: priv.started && layer.effectiveMode === "live" && layer.redrawScheduler !== null
        && !layer.redrawScheduler.paused
    readonly property bool checkTimerRunning: checkTimer.running
    readonly property bool requestTimerRunning: requestTimer.running

    // A new map is shown (the front image became Ready): the view redraws once.
    signal mapShown()

    // --- Images -------------------------------------------------------------------------

    Image {
        id: imageA
        objectName: "cloudMapImageA"
        visible: false
        mipmap: true
        smooth: true
        asynchronous: true
        cache: true
        onStatusChanged: layer.imageStatusChanged(imageA)
    }

    Image {
        id: imageB
        objectName: "cloudMapImageB"
        visible: false
        mipmap: true
        smooth: true
        asynchronous: true
        cache: true
        onStatusChanged: layer.imageStatusChanged(imageB)
    }

    // --- Timers ---------------------------------------------------------------------------

    // The hub's next deadline for this view; armed only while the view is active.
    Timer {
        id: checkTimer
        repeat: false
        onTriggered: Clouds.sharedHub.evaluate(layer.now())
    }

    // The time limit of the request this view owns; runs only while it is in flight.
    Timer {
        id: requestTimer
        repeat: false
        onTriggered: Clouds.sharedHub.timedOut(priv.requestSeq, layer.now())
    }

    QtObject {
        id: priv

        property bool started: false
        property bool readyOnce: false
        // The owner holds the latch (holdReady): readyOnce stays false until releaseReady.
        property bool readyHeld: false
        property int front: 0
        // What the front image shows: "" (nothing), "bundled" or "live" (frontUrl, frontEtag).
        property string frontKind: ""
        property string frontUrl: ""
        property string frontEtag: ""
        // The front image is loading the bundled map directly (nothing was shown before).
        property bool frontLoading: false
        // The load in the back image: { kind: "bundled" | "live", seq, url, etag } or null.
        property var backLoad: null
        property int agentId: 0
        property var xhr: null
        property int requestSeq: 0
        property real lastCheckMs: NaN
    }

    // The callbacks the hub calls (clouds.mjs createHub).
    readonly property var hubCallbacks: ({
            startHead: (seq, url) => layer.startHead(seq, url),
            abortHead: () => layer.abortOwnHead(),
            loadVersion: (seq, vurl, url, etag) => layer.loadBack({ kind: "live", seq: seq, url: url, etag: etag }, vurl),
            dropLoad: () => layer.dropLiveLoad(),
            armRequestTimer: (seq, ms) => layer.armRequestTimer(seq, ms),
            stopRequestTimer: () => requestTimer.stop(),
            armCheckTimer: deadline => layer.armCheckTimer(deadline),
            changed: () => layer.refreshState()
        })

    // --- Functions ----------------------------------------------------------------------

    function now() {
        return layer.redrawScheduler.now();
    }

    function timeouts() {
        const t = layer.requestTimeoutMs;
        return {
            head: isFinite(t) && t > 0 ? t : Clouds.HEAD_TIMEOUT_MS,
            get: isFinite(t) && t > 0 ? t : Clouds.GET_TIMEOUT_MS
        };
    }

    function imageStatusChanged(image) {
        if (image === layer.front) {
            if (priv.frontLoading && image.status !== Image.Loading) {
                priv.frontLoading = false;
                if (image.status === Image.Ready)
                    layer.mapShown();
                else if (image.status === Image.Error)
                    console.warn("CloudLayer: the bundled cloud map failed to load: " + layer.bundledMap);
            }
            return;
        }
        const load = priv.backLoad;
        if (image !== layer.back || load === null)
            return;
        if (image.status === Image.Ready) {
            // Swap: the new map becomes the front, then the old one is released.
            priv.backLoad = null;
            const old = layer.front;
            priv.front = 1 - priv.front;
            priv.frontKind = load.kind;
            priv.frontUrl = load.kind === "live" ? load.url : "";
            priv.frontEtag = load.kind === "live" ? load.etag : "";
            priv.frontLoading = false;
            old.source = "";
            layer.mapShown();
            if (load.kind === "live")
                Clouds.sharedHub.loadDone(priv.agentId, load.seq, true, layer.now());
            else
                layer.syncHub();
        } else if (image.status === Image.Error) {
            priv.backLoad = null;
            image.source = "";
            if (load.kind === "live")
                Clouds.sharedHub.loadDone(priv.agentId, load.seq, false, layer.now());
            else
                console.warn("CloudLayer: the bundled cloud map failed to load: " + layer.bundledMap);
        }
    }

    // Loads source into the back image; the swap follows when it is Ready.
    function loadBack(load, source) {
        priv.backLoad = load;
        const image = layer.back;
        image.source = source;
        // A cached image can be Ready at once.
        if (priv.backLoad === load && image.status === Image.Ready)
            layer.imageStatusChanged(image);
    }

    function dropLiveLoad() {
        if (priv.backLoad !== null && priv.backLoad.kind === "live") {
            priv.backLoad = null;
            layer.back.source = "";
        }
    }

    function dropBundledLoad() {
        if (priv.backLoad !== null && priv.backLoad.kind === "bundled") {
            priv.backLoad = null;
            layer.back.source = "";
        }
    }

    // Shows the bundled map: directly in the front image when nothing is shown, otherwise
    // through the back image and a swap.
    function showBundled() {
        const bundled = layer.bundledMap.toString();
        if (priv.frontKind === "bundled" && layer.front.source.toString() === bundled)
            return;
        if (priv.backLoad !== null && priv.backLoad.kind === "bundled" && layer.back.source.toString() === bundled)
            return;
        if (priv.frontKind === "") {
            priv.frontKind = "bundled";
            priv.frontUrl = "";
            priv.frontEtag = "";
            priv.frontLoading = true;
            layer.front.source = layer.bundledMap;
            if (priv.frontLoading && layer.front.status !== Image.Loading)
                layer.imageStatusChanged(layer.front);
        } else {
            layer.loadBack({ kind: "bundled", seq: 0, url: "", etag: "" }, layer.bundledMap);
        }
    }

    // Whether url is a live map of close views.
    function isCloseMap(url) {
        return url.endsWith(Clouds.liveImageUrl("/", Clouds.RESOLUTION_CLOSE));
    }

    // Releases the live map of close views, held or loading, and shows the bundled map in place of a
    // held one. Then the hub learns that this view holds no such map and decides by its usual rules when
    // the map of the view's zoom is loaded.
    function releaseCloseMap() {
        if (layer.closeMapAllowed || !layer.closeMapHeld)
            return;
        if (priv.backLoad !== null && priv.backLoad.kind === "live" && layer.isCloseMap(priv.backLoad.url))
            layer.dropLiveLoad();
        if (priv.frontKind === "live" && layer.isCloseMap(priv.frontUrl)) {
            priv.frontKind = "";
            priv.frontUrl = "";
            priv.frontEtag = "";
            layer.front.source = "";
            layer.showBundled();
        }
        layer.syncHub();
    }

    // Re-entering live mode while a live map is still in front cancels a pending bundled load, so
    // the live map stays and the view rejoins the hub reporting it.
    function applyMode() {
        if (!priv.started)
            return;
        const m = layer.effectiveMode;
        if (m === "off") {
            layer.leaveHub();
            priv.backLoad = null;
            priv.frontLoading = false;
            priv.frontKind = "";
            priv.frontUrl = "";
            priv.frontEtag = "";
            imageA.source = "";
            imageB.source = "";
        } else if (m === "bundled") {
            layer.leaveHub();
            layer.showBundled();
        } else {
            if (priv.frontKind === "")
                layer.showBundled();
            else if (priv.frontKind === "live")
                layer.dropBundledLoad();
            layer.joinHub();
        }
    }

    function joinHub() {
        if (priv.agentId === 0)
            priv.agentId = Clouds.sharedHub.register(layer.hubCallbacks);
        layer.syncHub();
    }

    function syncHub() {
        if (priv.agentId === 0)
            return;
        const t = layer.timeouts();
        const live = priv.frontKind === "live";
        Clouds.sharedHub.update(priv.agentId, {
            url: layer.liveUrl,
            active: layer.active,
            offsetMs: layer.checkOffsetMs,
            headTimeoutMs: t.head,
            getTimeoutMs: t.get,
            shownUrl: live ? priv.frontUrl : "",
            shownEtag: live ? priv.frontEtag : ""
        }, layer.now());
        if (!layer.active) {
            checkTimer.stop();
            requestTimer.stop();
        }
        layer.refreshState();
    }

    // Leaves the hub: stops this view's request and timers first.
    function leaveHub() {
        if (priv.agentId === 0)
            return;
        const id = priv.agentId;
        priv.agentId = 0;
        layer.abortOwnHead();
        requestTimer.stop();
        checkTimer.stop();
        layer.dropLiveLoad();
        Clouds.sharedHub.unregister(id, layer.now());
    }

    function startHead(seq, url) {
        layer.abortOwnHead();
        const xhr = new XMLHttpRequest();
        priv.xhr = xhr;
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE || priv.xhr !== xhr)
                return;
            priv.xhr = null;
            const ok = xhr.status >= 200 && xhr.status < 300;
            const etag = ok ? xhr.getResponseHeader("ETag") : "";
            Clouds.sharedHub.headDone(seq, xhr.status, etag ? etag : "", layer.now());
        };
        xhr.open("HEAD", url);
        xhr.send();
    }

    function abortOwnHead() {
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
        priv.lastCheckMs = Clouds.sharedHub.lastSuccessMs(layer.liveUrl);
    }

    function start() {
        priv.started = true;
        layer.applyMode();
        if (layer.ready && !priv.readyHeld)
            priv.readyOnce = true;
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
        if (layer.ready && priv.started)
            priv.readyOnce = true;
    }

    onReadyChanged: if (layer.ready && priv.started && !priv.readyHeld) priv.readyOnce = true
    onEffectiveModeChanged: layer.applyMode()
    onActiveChanged: layer.syncHub()
    onLiveUrlChanged: { layer.syncHub(); layer.refreshState(); }
    onCloseMapAllowedChanged: layer.releaseCloseMap()
    onBundledMapChanged: {
        if (!priv.started || layer.effectiveMode === "off" || priv.frontKind === "live")
            return;
        if (priv.frontKind === "bundled" && !priv.frontLoading)
            layer.loadBack({ kind: "bundled", seq: 0, url: "", etag: "" }, layer.bundledMap);
        else
            layer.showBundled();
    }

    Connections {
        target: layer.redrawScheduler
        function onClockRebased() {
            if (priv.agentId !== 0)
                Clouds.sharedHub.evaluate(layer.now());
        }
    }

    // Starts after the scheduler has started its clock (its Component.onCompleted).
    Component.onCompleted: Qt.callLater(layer.start)
    Component.onDestruction: layer.leaveHub()
}
