// SPDX-License-Identifier: MIT
// The shipped BC1 Milky Way map (build/package/contents/textures/milkyway.ktx) loads as an
// image of 4096x2048 texels under the OpenGL RHI on llvmpipe. Run by tools/render-test.sh:
// a compressed-texture image needs a hardware-accelerated scene graph, so under the offscreen
// platform (gate step (g)), where Qt Quick uses its software backend, it ends in Image.Error.
import QtQuick
import QtTest

TestCase {
    id: testCase
    name: "SkyTextures"
    when: windowShown
    width: 256
    height: 128

    Image {
        id: milkyWay
        anchors.fill: parent
        source: "../../build/package/contents/textures/milkyway.ktx"
    }

    function test_milkyWayLoads() {
        compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
        tryCompare(milkyWay, "status", Image.Ready, 20000);
        compare(milkyWay.sourceSize.width, 4096);
        compare(milkyWay.sourceSize.height, 2048);
    }
}
