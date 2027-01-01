// SPDX-License-Identifier: MIT
// The International Space Station over the Earth views: its path (shaders/isspath.vert and
// isspath.frag: from 45 minutes back to 95 minutes ahead, hidden behind the globe), its marker
// (shaders/issmarker.frag) and the label "ISS" beside the marker. The places come from iss.mjs for the
// orbit, the instant and the camera shown. EarthView loads the item only while there is an orbit to show
// (issLayerLoader), above the night sky and the Earth & Moon view's Moon. The view "Above the ISS" draws
// the path alone (markerOn), under the station's model. What it draws changes only in
// update(), which EarthView calls on each scheduler update: it owns no timer, animation, clock read or
// change handler. Marker, label, line width and distances are logical pixels times sizeScale.
// See docs/renderer.md "The space station's marker, label and path".
pragma ComponentBehavior: Bound

import QtQuick
import org.kde.ki18n
import "camera.mjs" as Camera
import "iss.mjs" as Iss

Item {
    id: issLayer

    // --- Inputs (EarthView) ---------------------------------------------------------------

    // The orbit shown (sgp4.mjs initOrbit(), null for none), the instant (ms since the Unix epoch) and
    // the camera (camera.mjs parameters) of the update, the device pixels per item pixel, and whether
    // the path is drawn and the marker with its label (without them neither is computed).
    property var orbit: null
    property real timeMs: NaN
    property var cameraParams: null
    property real devicePixelRatio: 1
    property bool pathOn: true
    property bool markerOn: true
    // Device pixels per logical pixel of what is drawn: the device pixel ratio; tests set it to stand in
    // for another ratio.
    property real sizeScale: issLayer.devicePixelRatio

    // --- State, as of the last update -------------------------------------------------------

    // The boxes no other text may cover: [x0, y0, x1, y1] in item pixels around the marker and its label
    // while the marker is shown, else empty.
    readonly property var takenBoxes: priv.takenBoxes

    // Called on each scheduler update, after the inputs have changed.
    function update() {
        const dpr = issLayer.devicePixelRatio > 0 ? issLayer.devicePixelRatio : 1;
        const usable = issLayer.orbit !== null && issLayer.cameraParams !== null && isFinite(issLayer.timeMs) && issLayer.width > 0 && issLayer.height > 0;
        // Item pixels per logical pixel. The label's font follows it, so its size is read afterwards.
        priv.dpr = dpr;
        priv.scale = issLayer.sizeScale > 0 ? issLayer.sizeScale / dpr : 1;

        const marker = usable && issLayer.markerOn ? Iss.markerAt(issLayer.orbit, issLayer.timeMs, issLayer.cameraParams, issLayer.width, issLayer.height, priv.scale) : null;
        priv.markerShown = marker !== null && marker.shown;
        priv.takenBoxes = priv.markerShown ? [issLayer.placeMarker(marker)] : [];

        const points = usable && issLayer.pathOn ? Iss.pathPoints(issLayer.orbit, issLayer.timeMs) : null;
        if (points !== null) {
            priv.points = Iss.pathMatrices(points).map(m => Qt.matrix4x4(m));
            // The Sun's direction is not used by the path.
            priv.frame = Camera.shaderUniforms({
                params: issLayer.cameraParams,
                sunDir: { x: 1, y: 0, z: 0 },
                width: issLayer.width,
                height: issLayer.height,
                devicePixelRatio: dpr,
                rect: { x: 0, y: 0, width: issLayer.width, height: issLayer.height }
            });
        }
        priv.pathShown = points !== null;
    }

    // Places the shown marker and its label; returns the box around both.
    function placeMarker(marker) {
        const half = issMarker.width / 2;
        const label = Iss.labelPlace(marker, issLabel.width, issLabel.height, issLayer.width, issLayer.height, priv.scale);
        priv.markerX = marker.x - half;
        priv.markerY = marker.y - half;
        priv.labelX = label.x;
        priv.labelY = label.y;
        return [Math.min(marker.x - half, label.x), Math.min(marker.y - half, label.y),
            Math.max(marker.x + half, label.x + issLabel.width), Math.max(marker.y + half, label.y + issLabel.height)];
    }

    function vector3(v) {
        return Qt.vector3d(v.x, v.y, v.z);
    }

    QtObject {
        id: priv

        property real dpr: 1
        property real scale: 1
        property bool markerShown: false
        property real markerX: 0
        property real markerY: 0
        property real labelX: 0
        property real labelY: 0
        property var takenBoxes: []
        property bool pathShown: false
        // The path's points in eight matrices, and the camera's uniforms for the whole item.
        property var points: [Qt.matrix4x4(), Qt.matrix4x4(), Qt.matrix4x4(), Qt.matrix4x4(), Qt.matrix4x4(), Qt.matrix4x4(), Qt.matrix4x4(), Qt.matrix4x4()]
        property var frame: ({
                camPos: { x: 0, y: 0, z: 0 },
                camForward: { x: 0, y: 0, z: 0 },
                camRight: { x: 0, y: 0, z: 0 },
                camUp: { x: 0, y: 0, z: 0 },
                planeMap: { x: 0, y: 0, z: 1, w: 1 }
            })
    }

    // The label as a message of the package's translation domain.
    KI18nContext {
        id: tr
        translationDomain: "plasma_wallpaper_io.github.m5x.earthlive"
    }

    ShaderEffect {
        id: issPath
        objectName: "issPath"

        anchors.fill: parent
        visible: priv.pathShown
        blending: true
        mesh: GridMesh {
            resolution: Qt.size(420, 1)
        }
        vertexShader: Qt.resolvedUrl("../shaders/isspath.vert.qsb")
        fragmentShader: Qt.resolvedUrl("../shaders/isspath.frag.qsb")

        property matrix4x4 p0: priv.points[0]
        property matrix4x4 p1: priv.points[1]
        property matrix4x4 p2: priv.points[2]
        property matrix4x4 p3: priv.points[3]
        property matrix4x4 p4: priv.points[4]
        property matrix4x4 p5: priv.points[5]
        property matrix4x4 p6: priv.points[6]
        property matrix4x4 p7: priv.points[7]
        property vector3d camPos: issLayer.vector3(priv.frame.camPos)
        property vector3d camForward: issLayer.vector3(priv.frame.camForward)
        property vector3d camRight: issLayer.vector3(priv.frame.camRight)
        property vector3d camUp: issLayer.vector3(priv.frame.camUp)
        property vector4d planeMap: Qt.vector4d(priv.frame.planeMap.x, priv.frame.planeMap.y, priv.frame.planeMap.z, priv.frame.planeMap.w)
        property vector2d pixelSize: Qt.vector2d(Math.max(issLayer.width * priv.dpr, 1), Math.max(issLayer.height * priv.dpr, 1))
        property real dpr: priv.dpr
        property real halfWidth: 0.6 * priv.scale * priv.dpr
        property real now: Iss.PATH_BACK_MIN / (Iss.PATH_BACK_MIN + Iss.PATH_AHEAD_MIN)
        property vector3d lineColour: Qt.vector3d(1, 0.85, 0.55)
    }

    ShaderEffect {
        id: issMarker
        objectName: "issMarker"

        x: priv.markerX
        y: priv.markerY
        width: Iss.MARKER_PX * priv.scale
        height: issMarker.width
        visible: priv.markerShown
        blending: true
        fragmentShader: Qt.resolvedUrl("../shaders/issmarker.frag.qsb")

        property vector3d markerColour: Qt.vector3d(1, 0.86, 0.55)
    }

    Text {
        id: issLabel
        objectName: "issLabel"

        x: priv.labelX
        y: priv.labelY
        visible: priv.markerShown
        text: tr.i18nc("@info label of the International Space Station's marker", "ISS")
        textFormat: Text.PlainText
        color: Qt.rgba(1, 232 / 255, 190 / 255, 0.9)
        style: Text.Outline
        styleColor: Qt.rgba(0, 0, 0, 0.6)
        font.pixelSize: Math.round(11 * priv.scale)
        font.weight: Font.DemiBold
        font.letterSpacing: 0.88 * priv.scale
    }
}
