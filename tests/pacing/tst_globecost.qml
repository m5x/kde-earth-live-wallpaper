// SPDX-License-Identifier: MIT
// The cost of the first frame that draws the globe (shaders/earth.frag), under Mesa llvmpipe on Xvfb
// (tools/pacing-test.sh). llvmpipe compiles a shader on the CPU when a frame uses it for the first time, and
// holds that frame until it is done; for the globe that is almost all of the frame's work
// (docs/renderer.md "Shader variants").
//
// Compared is the CPU time of this process, user and system, from /proc/self/stat
// (QML_XHR_ALLOW_FILE_READ=1, set by the script). The measure is the same time for a view of Mars: its shader
// (shaders/body.frag) is compiled on the same machine in the same seconds, so neither the host's speed nor its
// load decides the result. Each round opens a new window, whose graphics context starts without compiled
// shaders; the script switches Mesa's shader cache off for this file (MESA_SHADER_CACHE_DISABLE), or only the
// first round would compile them. Compared is the median of the rounds' ratios: one round is only a few dozen
// clock ticks, and other work on the host that shares the CPU's caches lengthens single measurements by up to
// half, which decides a sum but not the median of many rounds. The window is small, so drawing costs next to nothing.
//
// The maps are the small fixtures. The night sky, the clouds, the eclipse, the auroras, the space station and
// the live Sun image are off: the shader holds their terms all the same, and nothing else is compiled or
// requested.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/clouds.mjs" as Clouds
import "../../build/package/contents/ui/issorbit.mjs" as OrbitAgent

Item {
    id: root

    width: 96
    height: 54

    Component {
        id: windowComponent

        Window {
            width: 96
            height: 54
            visible: true
            color: "black"
        }
    }

    TestCase {
        id: testCase

        name: "GlobeCost"
        when: windowShown

        readonly property int rounds: 21
        // The largest allowed median ratio of the Earth's CPU time to that of Mars (docs/pacing.md "Tests" gives the
        // measured ones).
        readonly property real limit: 2.35
        // The CPU time of the rounds so far, clock ticks.
        readonly property var ticks: ({ mars: [], earth: [] })

        function init() {
            failOnWarning(/./);
        }

        function cleanupTestCase() {
            compare(JSON.stringify(OrbitAgent.sharedAgent.requestLog), "[]", "an orbit was requested");
            compare(JSON.stringify(Clouds.sharedHub.requestLog), "[]", "live-cloud requests were made");
        }

        function fixture(name) {
            return Qt.resolvedUrl("../../build/pacing/fixtures/" + name).toString();
        }

        // The CPU time of all threads of this process so far, in clock ticks (tst_isspathcost.qml).
        function cpuTicks() {
            const request = new XMLHttpRequest();
            request.open("GET", "file:///proc/self/stat", false);
            request.send();
            const text = request.responseText;
            const fields = text.slice(text.lastIndexOf(")") + 2).split(" ");
            const ticks = Number(fields[11]) + Number(fields[12]);
            verify(ticks > 0, "no CPU time in /proc/self/stat: \"" + text + "\"");
            return ticks;
        }

        // Requests one frame and waits until a frame synchronised after the request has been swapped
        // (tests/pacing/tst_maxquality.qml): every frame requested before is then delivered.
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

        // The CPU time from the creation of a view of the body in the window until its first frames are drawn.
        function firstFrameTicks(component, window, body) {
            const before = cpuTicks();
            const view = component.createObject(window.contentItem, {
                width: window.width, height: window.height, body: body,
                cloudMode: "off", nightSky: false, solarEclipse: false, sunLiveImage: false, auroras: false, iss: false,
                dayMap: fixture("grey.png"), nightMap: fixture("night-black.png"), normalSpecularMap: fixture("flat.png"),
                bodyMapBase: fixture("set-0/planets/"),
                lat: 0, lon: 0, motion: "fixed", timeScale: 0, clockStart: Date.UTC(2026, 11, 23, 9, 46)
            });
            verify(view, "EarthView could not be instantiated");
            tryVerify(() => view.ready && view.shownBody === body, 30000, body + " is not shown");
            drainFrames(window);
            const ticks = cpuTicks() - before;
            view.destroy();
            return ticks;
        }

        // Each round is a row, because QtTest ends a function after five minutes, which the rounds together can take on
        // an overloaded host. The last row compares.
        function test_firstFrameOfTheGlobe_data() {
            const rows = [];
            for (let round = 1; round <= rounds; ++round)
                rows.push({ tag: "round " + round });
            return rows;
        }

        function test_firstFrameOfTheGlobe() {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const window = createTemporaryObject(windowComponent, root);
            verify(window, "the window could not be created");
            tryVerify(() => window.visible, 30000, "the window is not visible");
            drainFrames(window);
            for (const body of ["mars", "earth"])
                ticks[body].push(firstFrameTicks(component, window, body));
            if (ticks.earth.length < rounds)
                return;

            verify(ticks.mars.every(t => t > 0), "Mars cost no CPU time");
            const ratios = ticks.earth.map((t, i) => t / ticks.mars[i]).sort((a, b) => a - b), median = ratios[(rounds - 1) / 2];
            console.log("CPU time in clock ticks, per round: Mars " + ticks.mars.join(", ") + ", the Earth "
                + ticks.earth.join(", ") + "; ratios " + ratios[0].toFixed(2) + " to " + ratios[rounds - 1].toFixed(2) + ", median "
                + median.toFixed(2));
            verify(median < limit, "the first frames of the globe cost " + median.toFixed(3) + " times the CPU time of Mars, not less than " + limit);
        }
    }
}
