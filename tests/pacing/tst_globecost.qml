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
// first round would compile them. Compared are the sums over the rounds, because one round is only a few dozen
// clock ticks. The window is small, so drawing costs next to nothing.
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

        readonly property int rounds: 9
        // The largest allowed ratio of the Earth's CPU time to that of Mars (docs/pacing.md "Tests" gives the
        // measured ones).
        readonly property real limit: 2.35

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

        function test_firstFrameOfTheGlobe() {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());

            const ticks = { mars: [], earth: [] };
            for (let round = 0; round < rounds; ++round) {
                const window = createTemporaryObject(windowComponent, root);
                verify(window, "the window could not be created");
                tryVerify(() => window.visible, 30000, "the window is not visible");
                drainFrames(window);
                for (const body of ["mars", "earth"])
                    ticks[body].push(firstFrameTicks(component, window, body));
                window.destroy();
                wait(0);
            }
            const sum = values => values.reduce((a, b) => a + b, 0);
            const mars = sum(ticks.mars), earth = sum(ticks.earth);
            console.log("CPU time in clock ticks, per round: Mars " + ticks.mars.join(", ") + ", the Earth "
                + ticks.earth.join(", ") + "; ratio of the sums " + (earth / mars).toFixed(2));
            verify(mars > 0, "Mars cost no CPU time");
            verify(earth < limit * mars, "the first frames of the globe cost " + earth + " clock ticks, not less than "
                + limit + " times the " + mars + " of Mars");
        }
    }
}
