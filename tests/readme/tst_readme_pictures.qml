// SPDX-License-Identifier: MIT
// The README pictures: the assembled EarthView (build/package, see tools/build.sh) with the
// shipped textures and the bundled cloud map at six fixed views, places and instants, each
// grabbed at 1280×720 and saved losslessly as build/readme-pictures/raw/<name>.png.
// tools/readme-pictures.sh encodes them as JPEG and compares them byte for byte with
// docs/images/<name>.jpg. The README's captions state the same views, places and instants.
// The clouds are the bundled map, so no case can reach the live-cloud server; the info line
// is left off, because its text depends on the fonts. The night sky is on (the stars and the
// Milky Way) and the constellations are off, as by default. In the first three cases the space
// station is switched off (iss: false); the earth-live-iss-* cases show it, on a fixed element set
// through issElementsOverride, so no case asks CelesTrak for the orbit.
import QtQuick
import QtTest
import "../../build/package/contents/ui/issorbit.mjs" as OrbitAgent
import "../node/fixtures/iss-reference.mjs" as Reference

// TestCase itself is invisible, so the views are parented to this visible root.
Item {
    id: root

    width: 1280
    height: 720

    TestCase {
        id: testCase

        name: "ReadmePictures"
        when: windowShown

        // The orbit of the ISS cases: a set of CelesTrak's, epoch 2026-12-22 13:02 UTC.
        readonly property var elements: Reference.ELEMENT_SETS.find(s => s.source === "celestrak-1.raw").elements

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        function cleanupTestCase() {
            compare(JSON.stringify(OrbitAgent.sharedAgent.requestLog), "[]", "an orbit was requested");
        }

        function localPath(relative) {
            const url = Qt.resolvedUrl(relative).toString();
            return decodeURIComponent(url.replace(/^file:\/\//, ""));
        }

        function test_picture_data() {
            return [
                { tag: "earth-live-whole-earth", view: "wholeEarth", lat: 50.09, lon: 14.40, time: "2024-03-20T17:30:00Z" },
                { tag: "earth-live-side-view", view: "sideView", lat: 28, lon: -20, time: "2024-06-20T19:00:00Z" },
                { tag: "earth-live-horizon", view: "horizon", lat: 45, lon: 10, time: "2024-06-20T18:00:00Z" },
                { tag: "earth-live-iss-whole-earth", view: "wholeEarth", lat: 50.09, lon: 14.40, time: "2026-12-23T09:46:00Z", iss: true },
                { tag: "earth-live-iss-chase", view: "issChase", lat: 50.09, lon: 14.40, time: "2026-12-22T15:08:00Z", iss: true },
                { tag: "earth-live-iss-above", view: "issAbove", lat: 50.09, lon: 14.40, time: "2026-12-23T05:08:00Z", iss: true }
            ];
        }

        function test_picture(data) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            frameSpy.target = root.Window.window;
            verify(frameSpy.valid, "the test window does not expose frameSwapped");

            // The clock starts at the instant and stands still; the camera stays above the place.
            const properties = {
                width: root.width,
                height: root.height,
                view: data.view,
                lat: data.lat,
                lon: data.lon,
                motion: "fixed",
                timeScale: 0,
                clockStart: new Date(data.time).getTime(),
                cloudMode: "bundled",
                iss: false
            };
            if (data.iss)
                Object.assign(properties, { iss: true, issElementsOverride: elements, issUrl: "http://127.0.0.1:9/no-celestrak" });
            const view = createTemporaryObject(component, root, properties);
            verify(view, "EarthView could not be instantiated");
            const effect = findChild(view, "earthEffect");
            verify(effect, "ShaderEffect 'earthEffect' not found");
            const normalSpecular = findChild(view, "normalSpecularImage");
            verify(normalSpecular, "Image 'normalSpecularImage' not found");
            const clouds = findChild(view, "cloudLayer");
            verify(clouds, "CloudLayer 'cloudLayer' not found");

            // Every texture loaded, the bundled cloud map shown and the view ready.
            tryVerify(() => view.ready && normalSpecular.status === Image.Ready
                && clouds.front.status === Image.Ready
                && clouds.front.source.toString() === view.bundledCloudMap.toString(),
                60000, "the view did not become ready");
            verify(effect.status !== ShaderEffect.Error, "shader error: " + effect.log);
            // The night sky drawn (its star table loaded) and its Milky Way map settled: not loading
            // and, once loaded, shown by an update.
            verify(view.nightSky, "the night sky is on by default");
            verify(!view.skyLabels, "the constellations are off by default");
            tryVerify(() => findChild(view, "nightSky") !== null && findChild(view, "nightSky").ready, 60000,
                "the night sky did not become ready");
            const milkyWay = findChild(view, "milkyWay"), milkyWayImage = findChild(view, "milkyWayImage");
            tryVerify(() => milkyWayImage.status !== Image.Loading && (milkyWayImage.status !== Image.Ready || milkyWay.shown),
                60000, "the Milky Way map did not settle");
            tryVerify(() => findChild(view, "skyBodies").settled, 60000, "the night sky's Moon map did not settle");
            if (data.iss)
                waitForStation(view, data);
            else
                compare(findChild(view, "issLayer"), null, "the station is switched off");

            // Two frames rendered with everything loaded.
            for (let i = 0; i < 2; ++i) {
                frameSpy.clear();
                effect.update();
                frameSpy.wait(30000);
            }

            const image = grabImage(view);
            compare(image.width, root.width, "grabbed image width");
            compare(image.height, root.height, "grabbed image height");

            // Neither uniform nor all black: the globe was drawn.
            let lowest = 255, highest = 0;
            for (let y = 4; y < image.height; y += 8) {
                for (let x = 4; x < image.width; x += 8) {
                    const value = Math.max(image.red(x, y), image.green(x, y), image.blue(x, y));
                    lowest = Math.min(lowest, value);
                    highest = Math.max(highest, value);
                }
            }
            verify(highest > 40, data.tag + ": the picture is all black (brightest sample " + highest + ")");
            verify(highest - lowest > 40, data.tag + ": the picture is uniform (samples " + lowest + " to " + highest + ")");

            // tools/readme-pictures.sh checks that every picture was written.
            image.save(localPath("../../build/readme-pictures/raw/" + data.tag + ".png"));
        }

        // Waits until the station is drawn: in Whole Earth its marker with the label, inside the frame;
        // in the ISS views its model, on the live orbit and without marker and label.
        function waitForStation(view, data) {
            const layer = () => findChild(view, "issLayer");
            if (data.view === "wholeEarth") {
                tryVerify(() => layer() !== null && findChild(view, "issMarker").visible, 60000, "the marker is not shown");
                const marker = findChild(view, "issMarker"), label = findChild(view, "issLabel");
                for (const item of [marker, label])
                    verify(item.visible && item.x >= 0 && item.y >= 0 && item.x + item.width <= view.width && item.y + item.height <= view.height,
                        item.objectName + " is not inside the frame");
                verify(findChild(view, "issPath").visible, "the path is not shown");
                return;
            }
            tryVerify(() => findChild(view, "issModel") !== null && findChild(view, "issModel").shown, 60000, "the model is not shown");
            verify(findChild(view, "issModelMesh").status !== ShaderEffect.Error, "shader error: " + findChild(view, "issModelMesh").log);
            verify(view.issLive, "the view does not fly the live orbit");
            if (data.view === "issChase") {
                compare(layer(), null, "ISS Chase draws neither marker, label nor path");
                return;
            }
            verify(layer() !== null && findChild(view, "issPath").visible, "the path is not shown");
            verify(!findChild(view, "issMarker").visible, "the marker is shown");
            verify(!findChild(view, "issLabel").visible, "the label is shown");
        }
    }
}
