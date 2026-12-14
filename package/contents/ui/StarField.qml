// SPDX-License-Identifier: MIT
// The star field of the night sky: every star of the star table (contents/textures/star-table.png,
// read as data/sky-tables.mjs describes it) drawn as one quad of a GridMesh by
// shaders/stars.vert and shaders/stars.frag, at its true direction, with upstream's colour and
// brightness as a pixel-integrated Gaussian, hidden by the Earth's limb and added over what lies
// below. A GridMesh has 16-bit indices, so the stars are split into meshes of at most 8192 stars
// (8 vertices each, 65,536 vertices). NightSky.qml provides the inputs and decides when the field
// is shown; the field owns no timer and reads no clock. See docs/renderer.md "Night sky".
pragma ComponentBehavior: Bound

import QtQuick
import "../data/sky-tables.mjs" as SkyTables

Item {
    id: field

    // --- Inputs (NightSky.qml) ------------------------------------------------------------

    // Camera.shaderUniforms() for the whole item (null before the first update), the
    // sky.mjs skyMatrix() of the instant (null before the first update), the star exposure
    // (sky.mjs exposure().starExposure), the factor on the star size (the device pixel ratio)
    // and the device pixels per item pixel.
    property var frame: null
    property var skyMatrix: null
    property real exposure: 2.2
    property real sizeScale: 1
    property real devicePixelRatio: 1

    // --- Constants and state ----------------------------------------------------------------

    // The smallest sigma of a star's Gaussian, logical pixels (docs/decisions.md "Night sky");
    // the shader uses minSigmaPx · sizeScale device pixels.
    readonly property real minSigmaPx: 0.7
    // Stars per mesh: 65,536 vertices (16-bit indices) / 8 vertices per star.
    readonly property int starsPerMesh: 8192
    // True once the star table is loaded.
    readonly property bool tableReady: tableImage.status === Image.Ready
    // Emitted once, when the star table is loaded (also when it was ready at creation).
    signal loaded()

    // The meshes: [{ first, count }] covering every star in table order.
    readonly property var chunks: {
        const result = [];
        for (let first = 0; first < SkyTables.STAR_COUNT; first += field.starsPerMesh)
            result.push({ first: first, count: Math.min(field.starsPerMesh, SkyTables.STAR_COUNT - first) });
        return result;
    }

    // The sky matrix as a 4×4 rotation (w = 0 passes directions through); identity before the
    // first update.
    readonly property matrix4x4 skyToEarth: {
        const m = field.skyMatrix;
        if (!m)
            return Qt.matrix4x4(1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1);
        return Qt.matrix4x4(m[0], m[1], m[2], 0, m[3], m[4], m[5], 0, m[6], m[7], m[8], 0, 0, 0, 0, 1);
    }
    // The camera uniforms, finite and drawing nothing (zero view direction) before the first update.
    readonly property var uniforms: field.frame ? field.frame : ({
            camPos: { x: 0, y: 0, z: 0 },
            camForward: { x: 0, y: 0, z: 0 },
            camRight: { x: 0, y: 0, z: 0 },
            camUp: { x: 0, y: 0, z: 0 },
            planeMap: { x: 0, y: 0, z: 1, w: 1 },
            planePerPixel: 1
        })
    readonly property real dpr: field.devicePixelRatio > 0 ? field.devicePixelRatio : 1

    // Asks every mesh for one redraw (NightSky.update(), on a scheduler update).
    function update() {
        for (let i = 0; i < meshes.count; ++i) {
            const mesh = meshes.itemAt(i);
            if (mesh)
                mesh.update();
        }
    }

    function vector3(v) {
        return Qt.vector3d(v.x, v.y, v.z);
    }

    // Reads the image's status directly: in its onStatusChanged handler the tableReady binding may
    // not have been re-evaluated yet.
    function notifyLoaded() {
        if (tableImage.status === Image.Ready && !priv.loadedSent) {
            priv.loadedSent = true;
            field.loaded();
        }
    }

    Component.onCompleted: field.notifyLoaded()

    QtObject {
        id: priv

        property bool loadedSent: false
    }

    // The star table (invisible): RGB8 data, sampled with nearest filtering and no mipmaps.
    Image {
        id: tableImage
        objectName: "starTableImage"
        visible: false
        source: Qt.resolvedUrl("../textures/star-table.png")
        smooth: false
        mipmap: false
        asynchronous: true
        onStatusChanged: field.notifyLoaded()
    }

    Repeater {
        id: meshes

        model: field.chunks

        ShaderEffect {
            id: starMesh

            required property var modelData
            required property int index

            objectName: "starMesh" + starMesh.index
            anchors.fill: parent
            blending: true
            mesh: GridMesh {
                resolution: Qt.size(4 * starMesh.modelData.count - 1, 1)
            }
            vertexShader: Qt.resolvedUrl("../shaders/stars.vert.qsb")
            fragmentShader: Qt.resolvedUrl("../shaders/stars.frag.qsb")

            property matrix4x4 skyToEarth: field.skyToEarth
            property vector3d camPos: field.vector3(field.uniforms.camPos)
            property vector3d camForward: field.vector3(field.uniforms.camForward)
            property vector3d camRight: field.vector3(field.uniforms.camRight)
            property vector3d camUp: field.vector3(field.uniforms.camUp)
            property vector4d planeMap: Qt.vector4d(field.uniforms.planeMap.x, field.uniforms.planeMap.y,
                field.uniforms.planeMap.z, field.uniforms.planeMap.w)
            property real planePerPixel: field.uniforms.planePerPixel
            property vector2d pixelSize: Qt.vector2d(Math.max(field.width * field.dpr, 1), Math.max(field.height * field.dpr, 1))
            property real exposure: field.exposure
            property real sizeScale: field.sizeScale
            property real minSigma: field.minSigmaPx * field.sizeScale
            property real starsInMesh: starMesh.modelData.count
            property real firstStar: starMesh.modelData.first
            property vector2d tableSize: Qt.vector2d(Math.max(tableImage.sourceSize.width, 1), Math.max(tableImage.sourceSize.height, 1))
            property real recordsPerRow: SkyTables.STAR_RECORDS_PER_ROW
            property real dpr: field.dpr
            property Image starTable: tableImage
        }
    }
}
