// SPDX-License-Identifier: MIT
// The cost of the first frame that draws the space station's path (IssLayer.qml, shaders/isspath.vert),
// under Mesa llvmpipe on Xvfb (tools/pacing-test.sh). llvmpipe compiles a shader on the CPU when a frame
// uses it for the first time, and holds that frame until it is done. Showing the path must cost less than
// the view's start with the globe and the station's marker did (docs/renderer.md "The space station's
// marker, label and path", Cost).
//
// Compared is the CPU time of this process, user and system, from /proc/self/stat
// (QML_XHR_ALLOW_FILE_READ=1, set by the script). Other processes on a loaded host lengthen the frame,
// not its CPU time. The script gives each test file its own process and empty cache directories, so the
// path is compiled here; a second view in this process would find it compiled, so there is one test.
//
// The elements come from tests/node/fixtures/iss-reference.mjs through issElementsOverride, and issUrl is a
// closed loopback port. The night sky, the clouds, the eclipse, the auroras and the live Sun image are off.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/clouds.mjs" as Clouds
import "../../build/package/contents/ui/issorbit.mjs" as OrbitAgent
import "../node/fixtures/iss-reference.mjs" as Reference

Item {
    id: root

    width: 960
    height: 540

    TestCase {
        id: testCase

        name: "IssPathCost"
        when: windowShown

        readonly property var elements: Reference.ELEMENT_SETS.find(s => s.source === "celestrak-1.raw").elements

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

        // The CPU time of all threads of this process so far, in clock ticks: fields 14 and 15 of
        // /proc/self/stat. Field 2, the command name in brackets, may hold spaces and brackets.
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

        function test_firstFrameWithPath() {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const window = root.Window.window;
            drainFrames(window);

            const before = cpuTicks();
            const view = createTemporaryObject(component, root, {
                width: root.width, height: root.height,
                cloudMode: "off", nightSky: false, solarEclipse: false, sunLiveImage: false, auroras: false,
                dayMap: fixture("grey.png"), nightMap: fixture("night-black.png"), normalSpecularMap: fixture("flat.png"),
                lat: 50.09, lon: 14.40, motion: "fixed", timeScale: 0, clockStart: Date.UTC(2026, 11, 23, 9, 46),
                iss: true, issPath: false, issUrl: "http://127.0.0.1:9/iss-off", issElementsOverride: elements
            });
            verify(view, "EarthView could not be instantiated");
            const shown = name => {
                const item = findChild(view, name);
                return item !== null && item.visible;
            };
            tryVerify(() => view.ready && shown("issMarker"), 30000, "the globe and the marker are not shown");
            drainFrames(window);
            verify(!shown("issPath"), "the path is shown before it is switched on");
            const globe = cpuTicks() - before;

            const start = cpuTicks();
            view.issPath = true;
            tryVerify(() => shown("issPath"), 30000, "the path is not shown");
            drainFrames(window);
            const path = cpuTicks() - start;

            console.log("CPU time in clock ticks: the globe and the marker " + globe + ", the path " + path
                + ", ratio " + (path / globe).toFixed(2));
            verify(globe > 0, "the globe cost no CPU time");
            verify(path < globe, "the first frame with the path cost " + path + " clock ticks, the globe and the marker " + globe);
        }
    }
}
