// SPDX-License-Identifier: MIT
// The night sky: the container of the night-sky items, which are drawn over the whole view
// (MilkyWay.qml: the Milky Way, under StarField.qml: the stars, under SkyBodies.qml: the planets
// as points and the Moon as a lit disc), and, while the constellations are on, of SkyLabels.qml
// over them (the constellation figures, names and deep-sky objects, and the names of the Moon and
// the planets). The Milky Way, the stars and the planets add their light to what lies below; the
// Moon's disc is drawn over it. It turns EarthView's inputs into the items' shared inputs: the
// camera uniforms for the whole view, the sky matrix of the instant (sky.mjs: precession to the
// date and the Earth's rotation) and upstream's exposure (sky.mjs exposure(): the star exposure,
// dark, deep and the Milky Way strength). It changes what it draws only in update(), which
// EarthView calls on each scheduler update, so nothing changes while the view is paused; it owns no
// timer, animation or clock read. See docs/renderer.md "Night sky", "Milky Way" and "The Moon and
// the planets".
pragma ComponentBehavior: Bound

import QtQuick
import "camera.mjs" as Camera
import "sky.mjs" as Sky

Item {
    id: sky

    // --- Inputs (EarthView) ---------------------------------------------------------------

    // The instant shown (ms since the Unix epoch, NaN before the first update), the camera
    // shown (camera.mjs parameters, null before the first update), the unit direction to the
    // Sun, the device pixels per item pixel and whether the globe is shown (its textures loaded).
    property real timeMs: NaN
    property var cameraParams: null
    property var sunDirection: null
    property real devicePixelRatio: 1
    property bool globeShown: false
    // The factor on the stars' size: the device pixel ratio (docs/decisions.md "Night sky");
    // tests set it to stand in for another ratio.
    property real sizeScale: sky.devicePixelRatio
    // The Milky Way map (EarthView.milkyWayMap) and the Moon map (EarthView.skyMoonMap).
    property url milkyWayMap
    property url moonMap
    // Whether the constellations are on (EarthView.skyLabels as of the last scheduler update):
    // SkyLabels.qml exists only while it is true.
    property bool labelsOn: false
    // The Earth's shadow at the Moon (EarthView.lunarShadow): the sky Moon's lunar-eclipse term.
    property var lunarShadow: null
    // Whether the Earth & Moon view draws its own Moon (EarthView, as of the last scheduler update):
    // the sky Moon is then not drawn and its map not loaded (SkyBodies.moonSuppressed).
    property bool moonSuppressed: false
    // Whether the Moon and the planets are drawn (EarthView: only while the Earth is the body drawn,
    // as of the last scheduler update): SkyBodies.qml exists only while it is true, so without it
    // nothing of them is loaded, computed or drawn.
    property bool bodiesOn: true
    // Whether the sky is always "day" (EarthView: while the Sun is the body drawn, as of the last
    // scheduler update): the exposure is then sky.mjs SUN_EXPOSURE (upstream's cd = 1) at every
    // camera, so only the bright stars are drawn, the Milky Way map is never requested and the
    // constellation figures are faded as by day. False (the default) leaves the exposure to the
    // camera and the Sun's direction.
    property bool alwaysDay: false
    // Boxes [x0, y0, x1, y1] in item pixels that no text of the sky may overlap (EarthView: the space
    // station's marker and label as of the update).
    property var takenBoxes: []

    // --- Derived inputs ---------------------------------------------------------------------

    readonly property var frame: sky.cameraParams && sky.sunDirection && sky.width > 0 && sky.height > 0
        ? Camera.shaderUniforms({
            params: sky.cameraParams,
            sunDir: sky.sunDirection,
            width: sky.width,
            height: sky.height,
            devicePixelRatio: sky.devicePixelRatio,
            rect: { x: 0, y: 0, width: sky.width, height: sky.height }
        }) : null
    readonly property var skyMatrix: isFinite(sky.timeMs) ? Sky.skyMatrix(sky.timeMs) : null
    // Upstream's exposure for the camera of the frame (sky.mjs exposure(), or SUN_EXPOSURE while
    // alwaysDay), null before the first update.
    readonly property var skyExposure: !sky.frame ? null : sky.alwaysDay ? Sky.SUN_EXPOSURE
        : Sky.exposure(sky.frame.camPos, sky.sunDirection)
    readonly property real exposure: sky.skyExposure ? sky.skyExposure.starExposure : Sky.DAY_STAR_EXPOSURE

    // --- State ------------------------------------------------------------------------------

    // True while the night sky is drawn: as of the last update, the star table and the globe
    // were loaded and the inputs were there.
    readonly property bool ready: priv.shown
    // Emitted once when the star table has loaded, and once when the constellations' line table has
    // loaded; EarthView asks the scheduler for an update.
    signal loaded()
    // Emitted once when the Milky Way map has loaded; EarthView asks the scheduler for an update.
    signal milkyWayReady()
    // Emitted once when the Moon map has loaded; EarthView asks the scheduler for an update.
    signal moonMapReady()

    // Called on each scheduler update: latches whether the sky is drawn and redraws its items.
    function update() {
        priv.shown = starField.tableReady && sky.globeShown && sky.frame !== null && sky.skyMatrix !== null;
        milkyWay.update();
        starField.update();
        if (skyBodiesLoader.item)
            (skyBodiesLoader.item as SkyBodies).update();
        if (skyLabelsLoader.item)
            (skyLabelsLoader.item as SkyLabels).update();
    }

    QtObject {
        id: priv

        property bool shown: false
    }

    // Under the stars: declared first, so the stars add onto it.
    MilkyWay {
        id: milkyWay
        objectName: "milkyWay"

        anchors.fill: parent
        visible: priv.shown
        map: sky.milkyWayMap
        frame: sky.frame
        skyToEarth: starField.skyToEarth
        dark: sky.skyExposure ? sky.skyExposure.dark : 0
        deep: sky.skyExposure ? sky.skyExposure.deep : 0
        strength: sky.skyExposure ? sky.skyExposure.milkyWayStrength : 0

        onMapReady: sky.milkyWayReady()
    }

    StarField {
        id: starField
        objectName: "starField"

        anchors.fill: parent
        visible: priv.shown
        frame: sky.frame
        skyMatrix: sky.skyMatrix
        exposure: sky.exposure
        sizeScale: sky.sizeScale
        devicePixelRatio: sky.devicePixelRatio

        onLoaded: sky.loaded()
    }

    // The planets and the Moon over the stars, loaded synchronously while bodiesOn is true, so the
    // update that switches them on draws them.
    Loader {
        id: skyBodiesLoader
        objectName: "skyBodiesLoader"

        anchors.fill: parent
        active: sky.bodiesOn
        sourceComponent: SkyBodies {
            objectName: "skyBodies"

            visible: priv.shown
            timeMs: sky.timeMs
            cameraParams: sky.cameraParams
            sunDirection: sky.sunDirection
            devicePixelRatio: sky.devicePixelRatio
            exposure: sky.exposure
            sizeScale: sky.sizeScale
            frame: sky.frame
            moonMap: sky.moonMap
            lunarShadow: sky.lunarShadow
            moonSuppressed: sky.moonSuppressed

            onMoonMapReady: sky.moonMapReady()
        }
    }

    // The constellations over the stars: declared last, so they draw on top. Loaded synchronously
    // while labelsOn is true, so the update that switches them on lays them out.
    Loader {
        id: skyLabelsLoader
        objectName: "skyLabelsLoader"

        anchors.fill: parent
        active: sky.labelsOn
        sourceComponent: SkyLabels {
            visible: priv.shown
            frame: sky.frame
            skyMatrix: sky.skyMatrix
            cameraParams: sky.cameraParams
            dark: sky.skyExposure ? sky.skyExposure.dark : 0
            sizeScale: sky.sizeScale
            devicePixelRatio: sky.devicePixelRatio
            // Written by the SkyBodies update, which update() calls first; none without the bodies.
            bodyAnchors: skyBodiesLoader.item ? (skyBodiesLoader.item as SkyBodies).labelAnchors : []
            takenBoxes: sky.takenBoxes

            onLoaded: sky.loaded()
        }
    }
}
