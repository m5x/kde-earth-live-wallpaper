// SPDX-License-Identifier: MIT
// The Milky Way of the night sky: the BC1-compressed map contents/textures/milkyway.ktx (KTX 1.1,
// no mipmaps; read as data/sky-tables.mjs describes it) drawn over the whole view by one
// ShaderEffect (shaders/milkyway.frag), one texture sample per pixel at the pixel's J2000.0 sky
// direction through the stars' sky matrix, hidden by the Earth's limb and added over what lies
// below. NightSky.qml places it under the star items and provides its inputs.
//
// Lifecycle, driven only by update(), which NightSky calls on each scheduler update:
// - the map is requested in the first update whose view is dark (upstream's dark > 0.01) and kept
//   from then on, through day and night; before that no image is loaded;
// - the map reaching Image.Ready emits mapReady(), for which EarthView asks the scheduler for one
//   update; the update after it shows the map (latched in update(), so the load finishing never
//   changes the picture outside a scheduler update; in a paused view Qt Quick draws one frame for
//   it that repeats the picture, docs/pacing.md "Pause");
// - the effect is drawn while the map is shown and upstream's deep > 0.01, at upstream's
//   strength 0.085 · deep;
// - a map that ends in Image.Error logs one warning and is not retried; nothing is drawn and no
//   update is asked for.
// The item exists only while the night sky is on (EarthView's loader), so switching the night sky
// off releases the map and switching it on again requests it anew. It owns no timer, animation or
// clock read. See docs/renderer.md "Milky Way".
import QtQuick
import "../data/sky-tables.mjs" as SkyTables

Item {
    id: milkyWay

    // --- Inputs (NightSky.qml) ------------------------------------------------------------

    // The map (EarthView.milkyWayMap), Camera.shaderUniforms() for the whole item (null before the
    // first update), the sky matrix as StarField.skyToEarth gives it to the stars, and upstream's
    // exposure of the instant: dark, deep and the Milky Way strength (sky.mjs exposure()).
    property url map
    property var frame: null
    property matrix4x4 skyToEarth
    property real dark: 0
    property real deep: 0
    property real strength: 0

    // --- State ------------------------------------------------------------------------------

    // True from the first dark update on: the map is (being) loaded.
    readonly property bool requested: priv.requested
    // True when the loaded map is shown, as of the last update.
    readonly property bool shown: priv.shown
    // True while the map is drawn.
    readonly property bool drawn: milkyWayEffect.visible
    // Emitted once, when the map has loaded.
    signal mapReady()

    // Called on each scheduler update, before the star items redraw: requests the map in the first
    // dark update, latches whether the loaded map is shown and redraws the effect.
    function update() {
        if (!priv.requested && milkyWay.dark > 0.01)
            priv.requested = true;
        priv.shown = mapImage.status === Image.Ready;
        milkyWayEffect.update();
    }

    function vector3(v) {
        return Qt.vector3d(v.x, v.y, v.z);
    }

    QtObject {
        id: priv

        property bool requested: false
        property bool shown: false
    }

    // The camera uniforms, finite and drawing nothing (zero view direction) before the first update.
    readonly property var uniforms: milkyWay.frame ? milkyWay.frame : ({
            camPos: { x: 0, y: 0, z: 0 },
            camForward: { x: 0, y: 0, z: 0 },
            camRight: { x: 0, y: 0, z: 0 },
            camUp: { x: 0, y: 0, z: 0 },
            planeMap: { x: 0, y: 0, z: 1, w: 1 },
            planePerPixel: 1
        })

    // The map (invisible), loaded only once requested, with linear filtering; Qt uploads a
    // compressed texture without mipmaps.
    Image {
        id: mapImage
        objectName: "milkyWayImage"
        visible: false
        source: priv.requested ? milkyWay.map : ""
        smooth: true
        mipmap: false
        asynchronous: true
        onStatusChanged: {
            if (mapImage.status === Image.Ready)
                milkyWay.mapReady();
            else if (mapImage.status === Image.Error)
                console.warn("MilkyWay: the Milky Way map failed to load: " + mapImage.source);
        }
    }

    ShaderEffect {
        id: milkyWayEffect
        objectName: "milkyWayEffect"

        anchors.fill: parent
        visible: priv.shown && mapImage.status === Image.Ready && milkyWay.deep > 0.01
        blending: true
        fragmentShader: Qt.resolvedUrl("../shaders/milkyway.frag.qsb")

        property matrix4x4 skyToEarth: milkyWay.skyToEarth
        property vector3d camPos: milkyWay.vector3(milkyWay.uniforms.camPos)
        property vector3d camForward: milkyWay.vector3(milkyWay.uniforms.camForward)
        property vector3d camRight: milkyWay.vector3(milkyWay.uniforms.camRight)
        property vector3d camUp: milkyWay.vector3(milkyWay.uniforms.camUp)
        property vector4d planeMap: Qt.vector4d(milkyWay.uniforms.planeMap.x, milkyWay.uniforms.planeMap.y,
            milkyWay.uniforms.planeMap.z, milkyWay.uniforms.planeMap.w)
        property real planePerPixel: milkyWay.uniforms.planePerPixel
        property real strength: milkyWay.strength
        property real mapScale: SkyTables.MILKY_WAY_SCALE
        property Image milkyMap: mapImage
    }
}
