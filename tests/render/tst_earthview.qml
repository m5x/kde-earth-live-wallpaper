// SPDX-License-Identifier: MIT
// Headless render test: loads the assembled EarthView, waits for the shader to be
// compiled and a frame to be rendered with it, and saves the grabbed frame for
// tools/render-test.sh to compare against the committed reference image.
import QtQuick
import QtTest

// TestCase itself is invisible, so the view under test is parented to this visible root.
Item {
    id: root

    readonly property int viewWidth: 128
    readonly property int viewHeight: 64

    width: viewWidth
    height: viewHeight

    TestCase {
        id: testCase

        name: "EarthView"
        when: windowShown

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        function localPath(relative) {
            const url = Qt.resolvedUrl(relative).toString();
            return decodeURIComponent(url.replace(/^file:\/\//, ""));
        }

        function test_gradient() {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");

            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());

            frameSpy.target = root.Window.window;
            verify(frameSpy.valid, "the test window does not expose frameSwapped");

            const view = createTemporaryObject(component, root, {
                width: root.viewWidth,
                height: root.viewHeight
            });
            verify(view, "EarthView could not be instantiated");

            const effect = findChild(view, "earthEffect");
            verify(effect, "ShaderEffect 'earthEffect' not found");
            tryCompare(effect, "status", ShaderEffect.Compiled, 10000);

            // Wait for a frame rendered after the shader was compiled.
            frameSpy.clear();
            effect.update();
            frameSpy.wait(10000);

            const image = grabImage(view);
            compare(image.width, root.viewWidth, "grabbed image width");
            compare(image.height, root.viewHeight, "grabbed image height");
            image.save(localPath("../../build/render/earthview-gradient.png"));
        }
    }
}
