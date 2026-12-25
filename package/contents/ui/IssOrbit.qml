// SPDX-License-Identifier: MIT
// The orbit of the ISS for one EarthView: the station's elements from CelesTrak (issorbit.mjs), held
// in `elements` and changed only by the scheduler's updates. When the elements to be shown differ from
// the committed ones the view is asked for one update (shownChanged), and that update commits them
// (commit()); so nothing changes while the view is paused, and elements that arrive while paused are
// committed by the resume's update. The item is the view's agent of the orbit's state machine
// (issorbit.mjs sharedAgent): it reports what the view wants (the Earth shown with the station wanted,
// and whether the view is paused) and performs the requests the agent decides on with one
// XMLHttpRequest on the GUI thread (the answer is one row of text), with two single-shot timers (the
// next request, the request's time limit). A request nobody active wants any more (pause, leave,
// destruction) is aborted. Failures and time-outs are silent; the agent warns once when CelesTrak
// refused twice and it asks no more. `failed` tells a view that needs an orbit that none is to be waited
// for: its owner asks for an update when it changes. Elements set by hand (elementsOverride, a test input) replace the
// agent. With a `store` the agent reads its record of the last answer there and writes it after a new one, so
// that a start soon after sends no request; without one every start begins with nothing. Time comes only from
// the scheduler's now(). See docs/iss-data.md.
pragma ComponentBehavior: Bound

import QtQuick
import "issorbit.mjs" as OrbitAgent

Item {
    id: root

    visible: false

    // --- Inputs -----------------------------------------------------------------------

    // The view's redraw scheduler: its clock (now(), timeScale), paused and clockRebased.
    property RedrawScheduler redrawScheduler: null
    // The Earth is shown and the station is wanted: the view takes part in the requests and holds the
    // elements (unless elementsOverride is set).
    property bool wanted: false
    // The elements' URL; tests point it at a loopback server.
    property string url: OrbitAgent.ORBIT_URL
    // Elements in place of a request (sgp4.mjs parseCsv's fields; a test input, null for none): while
    // they are set the view does not take part in requests.
    property var elementsOverride: null
    // Offset within each 12-hour window, ms (NaN = the process's random fraction), and the request's
    // time limit, real ms (NaN = issorbit.mjs REQUEST_TIMEOUT_MS). Tests set them.
    property real checkOffsetMs: NaN
    property real requestTimeoutMs: NaN
    // Where the agent's record is kept (IssStore.qml, or any object with load() and save(text)); null for
    // nowhere. The agent decides when it is read and written, and writes only through an active view.
    property var store: null

    // --- Outputs ------------------------------------------------------------------------

    // The committed elements (sgp4.mjs parseCsv's fields); null for none. Not filtered by their age.
    readonly property var elements: priv.elements
    // The number of element sets committed.
    readonly property int commits: priv.commits
    // Scheduler time of the last successful request for the URL; NaN before.
    readonly property real lastCheckMs: priv.lastCheckMs
    // Joined (wanted, no override) and not paused: only then is a request sent for the view.
    readonly property bool active: priv.started && root.wanted && root.elementsOverride === null
        && root.redrawScheduler !== null && !root.redrawScheduler.paused
    readonly property bool checkTimerRunning: checkTimer.running
    readonly property bool requestTimerRunning: requestTimer.running
    // Joined (wanted, no override) without any elements after a failure or a refusal: elements may come
    // much later or never. A change posts no update by itself.
    readonly property bool failed: priv.failed

    // The committed elements are to change: the view asks for one update, which calls commit().
    signal shownChanged()

    // --- Timers ---------------------------------------------------------------------------

    // The agent's next request for this view; armed only while the view is active and the clock runs.
    Timer {
        id: checkTimer
        repeat: false
        onTriggered: OrbitAgent.sharedAgent.evaluate(root.now())
    }

    // The time limit of the request this view owns; runs only while it is in flight.
    Timer {
        id: requestTimer
        repeat: false
        onTriggered: OrbitAgent.sharedAgent.timedOut(priv.timerSeq, root.now())
    }

    QtObject {
        id: priv

        // The item has started (after the scheduler: it has registered with the agent) and stopped.
        property bool started: false
        property bool stopped: false
        property int agentId: 0
        // The agent's elements for the view (null while it has not joined), and the committed ones.
        property var held: null
        property var elements: null
        property int commits: 0
        // The XMLHttpRequest in progress, and the sequence id of the request whose time limit runs.
        property var xhr: null
        property int timerSeq: 0
        property real lastCheckMs: NaN
        property bool failed: false
    }

    // The callbacks the agent calls (issorbit.mjs createAgent).
    readonly property var agentCallbacks: ({
            startGet: (seq, url) => root.startGet(seq, url),
            abortGet: () => root.abortOwnGet(),
            show: elements => root.showHeld(elements),
            armRequestTimer: (seq, ms) => root.armRequestTimer(seq, ms),
            stopRequestTimer: () => requestTimer.stop(),
            armCheckTimer: deadline => root.armCheckTimer(deadline),
            changed: () => root.refreshState(),
            load: () => root.store !== null ? root.store.load() : "",
            save: (url, text) => {
                if (root.store !== null)
                    root.store.save(text);
            }
        })

    // --- Functions ----------------------------------------------------------------------

    function now() {
        return root.redrawScheduler.now();
    }

    // --- Commit ---

    // What the next update is to commit.
    function wantedElements() {
        if (!root.wanted)
            return null;
        return root.elementsOverride !== null ? root.elementsOverride : priv.held;
    }

    function askForUpdate() {
        if (!priv.stopped && root.wantedElements() !== priv.elements)
            root.shownChanged();
    }

    // Called by the view in each scheduler update.
    function commit() {
        const elements = root.wantedElements();
        if (elements === priv.elements)
            return;
        priv.elements = elements;
        if (elements !== null)
            priv.commits += 1;
    }

    function showHeld(elements) {
        priv.held = elements;
        root.askForUpdate();
    }

    // --- Requests ---

    // Reports what the view wants to the agent: joined while the station is wanted without an override,
    // active while joined and not paused.
    function syncAgent() {
        if (priv.agentId === 0)
            return;
        const t = root.requestTimeoutMs;
        OrbitAgent.sharedAgent.update(priv.agentId, {
            url: root.url,
            joined: root.wanted && root.elementsOverride === null,
            active: root.active,
            offsetMs: root.checkOffsetMs,
            timeoutMs: isFinite(t) && t > 0 ? t : OrbitAgent.REQUEST_TIMEOUT_MS
        }, root.now());
    }

    // Sends the agent's GET, without any header of its own; its answer reports getDone.
    function startGet(seq, url) {
        root.abortOwnGet();
        const xhr = new XMLHttpRequest();
        priv.xhr = xhr;
        xhr.onreadystatechange = function () {
            // status may be read only in DONE; abort() calls this too, after priv.xhr was cleared.
            if (xhr.readyState !== XMLHttpRequest.DONE || priv.xhr !== xhr)
                return;
            priv.xhr = null;
            OrbitAgent.sharedAgent.getDone(seq, {
                status: xhr.status,
                text: xhr.responseText,
                responseUrl: xhr.responseURL
            }, root.now());
        };
        xhr.open("GET", url);
        xhr.send();
    }

    function abortOwnGet() {
        const xhr = priv.xhr;
        priv.xhr = null;
        if (xhr !== null)
            xhr.abort();
    }

    function armRequestTimer(seq, ms) {
        priv.timerSeq = seq;
        requestTimer.interval = Math.max(1, Math.ceil(ms));
        requestTimer.restart();
    }

    // Arms the check timer for the scheduler instant deadline, converted to real time; stops it for
    // none and with a frozen clock.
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
        priv.lastCheckMs = OrbitAgent.sharedAgent.lastSuccessMs(root.url);
        const state = root.wanted && root.elementsOverride === null ? OrbitAgent.sharedAgent.state(root.url) : null;
        priv.failed = state !== null && state.elements === null && (state.failures > 0 || state.refusals > 0);
    }

    function start() {
        if (priv.stopped)
            return;
        priv.started = true;
        priv.agentId = OrbitAgent.sharedAgent.register(root.agentCallbacks);
        root.syncAgent();
        root.askForUpdate();
    }

    function stop() {
        priv.stopped = true;
        if (priv.agentId === 0)
            return;
        const id = priv.agentId;
        priv.agentId = 0;
        root.abortOwnGet();
        requestTimer.stop();
        checkTimer.stop();
        OrbitAgent.sharedAgent.unregister(id, root.now());
    }

    onActiveChanged: root.syncAgent()
    onWantedChanged: { root.syncAgent(); root.askForUpdate(); }
    onUrlChanged: root.syncAgent()
    onElementsOverrideChanged: { root.syncAgent(); root.askForUpdate(); }

    Connections {
        target: root.redrawScheduler
        function onClockRebased() {
            if (priv.agentId !== 0)
                OrbitAgent.sharedAgent.evaluate(root.now());
        }
    }

    // Starts after the scheduler has started its clock (its Component.onCompleted).
    Component.onCompleted: Qt.callLater(root.start)
    Component.onDestruction: root.stop()
}
