// SPDX-License-Identifier: MIT
// The Moon and the planets of the night sky, at their directions as seen from the camera
// (skybodies.mjs):
// - the planets: one small ShaderEffect per planet (shaders/skypoint.frag) with the star image of
//   its magnitude at the stars' exposure (skybodies.mjs starImage, the formulas of
//   shaders/stars.vert), drawn by the stars' rule (in front of the camera, not behind the Earth,
//   bright enough) and faded by the Earth's limb per pixel as a star is, its light added over what
//   lies below;
// - the Moon: a lit, textured disc (shaders/body.frag) on a ShaderEffect sized to the Moon's
//   rectangle, with its true phase and orientation, hidden per pixel where the Earth is in front,
//   drawn over what lies below; declared after the planets, so its disc hides the stars and
//   planets behind it. During a lunar eclipse the Earth's shadow darkens it (lunarShadow, the
//   lunar-eclipse term of shaders/body.frag). In the Earth & Moon view (moonSuppressed) EarthView
//   draws the Moon itself: this disc is not drawn and its map not loaded, the name stays.
// NightSky.qml places the item between the stars and the constellations and provides its inputs.
//
// Lifecycle, driven only by update(), which NightSky calls on each scheduler update:
// - every update computes the Moon (skybodies.mjs skyMoon), the planets (planetPoints) and the
//   anchors of their names (bodyLabelAnchors) once; no binding computes geometry;
// - the Moon map (contents/textures/moon-sky.jpg, its two halves side by side, mipmapped) is requested in the first update at
//   which the Moon is in frame and visible, and kept from then on; before that no image is loaded;
// - the map reaching Image.Ready emits moonMapReady(), for which EarthView asks the scheduler for
//   one update; the Moon is drawn from the update after it (latched in update(), so the load
//   finishing never changes the picture outside a scheduler update);
// - the Moon is drawn while, as of the last update, it is in frame and visible and the map is
//   ready; a map that ends in Image.Error logs one warning and is not retried, and the Moon is not
//   drawn.
// The item exists only while the night sky is on (NightSky.qml inside EarthView's loader). It owns
// no timer, animation or clock read. See docs/renderer.md "The Moon and the planets".
pragma ComponentBehavior: Bound

import QtQuick
import "skybodies.mjs" as Bodies

Item {
    id: bodies

    // --- Inputs (NightSky.qml) ------------------------------------------------------------

    // The instant shown (ms since the Unix epoch, NaN before the first update), the camera shown
    // (camera.mjs parameters, null before the first update), the unit direction to the Sun, the
    // device pixels per item pixel, the star exposure (sky.mjs exposure().starExposure), the factor
    // on the stars' size (the device pixel ratio), Camera.shaderUniforms() for the whole item (null
    // before the first update) and the Moon map (EarthView.skyMoonMap).
    property real timeMs: NaN
    property var cameraParams: null
    property var sunDirection: null
    property real devicePixelRatio: 1
    property real exposure: 2.2
    property real sizeScale: 1
    property var frame: null
    property url moonMap
    // The Earth's shadow at the Moon for timeMs (shadow.mjs lunarShadowGeometry), or null: the
    // Moon's lunar-eclipse uniforms (skybodies.mjs moonEclipseUniforms).
    property var lunarShadow: null
    // While true (the Earth & Moon view draws its own Moon), the Moon's disc is not drawn and its
    // map not requested; the Moon is still computed, so its name stays anchored to it.
    property bool moonSuppressed: false

    // --- State (read-only) ------------------------------------------------------------------

    // As of the last update: the skybodies.mjs skyMoon() result (null before the first update
    // with inputs), the planetPoints() result, the anchors of the names (bodyLabelAnchors; the
    // Moon's shown only while it is drawn) and the updates so far.
    readonly property var moon: priv.moon
    readonly property var planets: priv.planets
    readonly property var labelAnchors: priv.labelAnchors
    readonly property int updateCount: priv.updateCount
    // True from the first update with the Moon in frame and visible on: the map is (being) loaded.
    readonly property bool moonMapRequested: priv.mapRequested
    // True while the Moon is drawn, as of the last update.
    readonly property bool moonDrawn: priv.moonShown
    // True while the Moon map's state is settled: not requested, failed, or loaded and seen by an
    // update (tests wait for it before grabbing a frame).
    readonly property bool settled: moonImage.status === Image.Null || moonImage.status === Image.Error
        || (moonImage.status === Image.Ready && priv.readySeen)
    // Emitted once, when the Moon map has loaded.
    signal moonMapReady()

    readonly property real dpr: bodies.devicePixelRatio > 0 ? bodies.devicePixelRatio : 1

    // Called on each scheduler update: computes the Moon, the planets and the names' anchors,
    // requests the Moon map once the Moon is first in view, latches whether the Moon is drawn and
    // redraws the effects.
    function update() {
        priv.updateCount += 1;
        if (!(isFinite(bodies.timeMs) && bodies.cameraParams && bodies.sunDirection && bodies.width > 0 && bodies.height > 0)) {
            priv.moon = null;
            priv.planets = [];
            priv.labelAnchors = [];
            priv.moonShown = false;
            return;
        }
        const moon = Bodies.skyMoon({
            camera: bodies.cameraParams,
            width: bodies.width,
            height: bodies.height,
            devicePixelRatio: bodies.dpr,
            timeMs: bodies.timeMs,
            sunDirection: bodies.sunDirection,
            lunarShadow: bodies.lunarShadow
        });
        const planets = Bodies.planetPoints({
            camera: bodies.cameraParams,
            width: bodies.width,
            height: bodies.height,
            devicePixelRatio: bodies.dpr,
            timeMs: bodies.timeMs,
            exposure: bodies.exposure,
            sizeScale: bodies.sizeScale
        });
        const inView = moon.inFrame && moon.visible;
        if (inView && !bodies.moonSuppressed && !priv.mapRequested)
            priv.mapRequested = true;
        priv.moon = moon;
        priv.planets = planets;
        priv.readySeen = moonImage.status === Image.Ready;
        priv.moonShown = inView && priv.readySeen && !bodies.moonSuppressed;
        // The name follows the Moon that is drawn: this one, or the Earth & Moon view's own.
        const named = priv.moonShown || (inView && bodies.moonSuppressed);
        priv.labelAnchors = Bodies.bodyLabelAnchors({ timeMs: bodies.timeMs, moon: named ? moon : null, planets: planets });
        moonDisc.update();
        for (let i = 0; i < points.count; ++i) {
            const point = points.itemAt(i);
            if (point)
                point.update();
        }
    }

    function vector3(v) {
        return Qt.vector3d(v.x, v.y, v.z);
    }

    QtObject {
        id: priv

        property var moon: null
        property var planets: []
        property var labelAnchors: []
        property int updateCount: 0
        property bool mapRequested: false
        property bool moonShown: false
        property bool readySent: false
        property bool readySeen: false
        property bool errorLogged: false
    }

    // The whole view's camera uniforms, finite and drawing nothing (zero view direction) before the
    // first update.
    readonly property var viewUniforms: bodies.frame ? bodies.frame : ({
            camPos: { x: 0, y: 0, z: 0 },
            camForward: { x: 0, y: 0, z: 0 },
            camRight: { x: 0, y: 0, z: 0 },
            camUp: { x: 0, y: 0, z: 0 },
            planeMap: { x: 0, y: 0, z: 1, w: 1 },
            planePerPixel: 1
        })

    // The Moon map (invisible), loaded only once requested, mipmapped; reads its status directly
    // (a binding on it may not have been re-evaluated yet in this handler).
    Image {
        id: moonImage
        objectName: "skyMoonImage"
        visible: false
        source: priv.mapRequested ? bodies.moonMap : ""
        mipmap: true
        smooth: true
        asynchronous: true
        onStatusChanged: {
            if (moonImage.status === Image.Ready && !priv.readySent) {
                priv.readySent = true;
                bodies.moonMapReady();
            } else if (moonImage.status === Image.Error && !priv.errorLogged) {
                priv.errorLogged = true;
                console.warn("SkyBodies: the Moon map failed to load: " + moonImage.source);
            }
        }
    }

    // The ring sampler's Image of the Moon's disc: never given a source, so Qt binds its dummy
    // texture there (docs/renderer.md "Other bodies").
    Image {
        id: moonRingImage
        objectName: "skyMoonRingImage"
        visible: false
    }

    // The planets: declared before the Moon, so the Moon's disc hides a planet behind it.
    Repeater {
        id: points

        model: Bodies.PLANET_IDS.length

        ShaderEffect {
            id: point

            required property int index
            readonly property var place: priv.planets.length > point.index ? priv.planets[point.index] : null
            // The item: a whole number of device pixels around the point, at a device-pixel corner.
            readonly property real reach: point.place ? Math.ceil(point.place.image.radius) + 1 : 1
            readonly property real cornerX: point.place ? Math.floor(point.place.x - point.reach) : 0
            readonly property real cornerY: point.place ? Math.floor(point.place.y - point.reach) : 0

            objectName: "skyPlanet:" + Bodies.PLANET_IDS[point.index]
            x: point.cornerX / bodies.dpr
            y: point.cornerY / bodies.dpr
            width: 2 * point.reach / bodies.dpr
            height: 2 * point.reach / bodies.dpr
            visible: point.place !== null && point.place.drawn && point.place.inFrame
            blending: true
            fragmentShader: Qt.resolvedUrl("../shaders/skypoint.frag.qsb")

            property vector3d camPos: bodies.vector3(bodies.viewUniforms.camPos)
            property vector3d camForward: bodies.vector3(bodies.viewUniforms.camForward)
            property vector3d camRight: bodies.vector3(bodies.viewUniforms.camRight)
            property vector3d camUp: bodies.vector3(bodies.viewUniforms.camUp)
            property vector4d planeMap: Qt.vector4d(bodies.viewUniforms.planeMap.x, bodies.viewUniforms.planeMap.y,
                bodies.viewUniforms.planeMap.z, bodies.viewUniforms.planeMap.w)
            property real planePerPixel: bodies.viewUniforms.planePerPixel
            property vector2d viewSize: Qt.vector2d(Math.max(bodies.width * bodies.dpr, 1), Math.max(bodies.height * bodies.dpr, 1))
            property vector2d itemOffset: Qt.vector2d(point.cornerX, point.cornerY)
            property vector2d itemSize: Qt.vector2d(2 * point.reach, 2 * point.reach)
            property vector2d centre: point.place ? Qt.vector2d(point.place.x - point.cornerX, point.place.y - point.cornerY) : Qt.vector2d(0, 0)
            property real sigma: point.place ? point.place.image.sigma : 1
            property real flux: point.place ? point.place.image.flux : 0
            property vector3d colour: point.place ? Qt.vector3d(point.place.colour[0], point.place.colour[1], point.place.colour[2])
                : Qt.vector3d(0, 0, 0)
        }
    }

    // The Moon's disc over the stars and planets.
    ShaderEffect {
        id: moonDisc
        objectName: "skyMoon"

        readonly property var u: priv.moon && priv.moon.uniforms ? priv.moon.uniforms : null

        x: priv.moon ? priv.moon.rect.x : 0
        y: priv.moon ? priv.moon.rect.y : 0
        width: priv.moon ? priv.moon.rect.width : 0
        height: priv.moon ? priv.moon.rect.height : 0
        visible: priv.moonShown && moonDisc.u !== null
        blending: true
        fragmentShader: Qt.resolvedUrl("../shaders/body.frag.qsb")

        property vector3d camPos: moonDisc.u ? bodies.vector3(moonDisc.u.camPos) : Qt.vector3d(0, 0, 10)
        property vector3d camForward: moonDisc.u ? bodies.vector3(moonDisc.u.camForward) : Qt.vector3d(0, 0, 0)
        property vector3d camRight: moonDisc.u ? bodies.vector3(moonDisc.u.camRight) : Qt.vector3d(0, 0, 0)
        property vector3d camUp: moonDisc.u ? bodies.vector3(moonDisc.u.camUp) : Qt.vector3d(0, 0, 0)
        property vector4d planeMap: moonDisc.u ? Qt.vector4d(moonDisc.u.planeMap.x, moonDisc.u.planeMap.y, moonDisc.u.planeMap.z,
            moonDisc.u.planeMap.w) : Qt.vector4d(0, 0, 1, 1)
        property real planePerPixel: moonDisc.u ? moonDisc.u.planePerPixel : 1
        property vector3d sunDir: moonDisc.u ? bodies.vector3(moonDisc.u.sunDir) : Qt.vector3d(1, 0, 0)
        // The Moon map holds its northern and southern halves side by side (docs/renderer.md "Textures").
        property vector2d mapTexSize: Qt.vector2d(Math.max(moonImage.sourceSize.width / 2, 1), Math.max(moonImage.sourceSize.height * 2, 1))
        property real mapHalves: 1
        property vector3d ambient: Qt.vector3d(Bodies.MOON_AMBIENT[0], Bodies.MOON_AMBIENT[1], Bodies.MOON_AMBIENT[2])
        property real rough: Bodies.MOON_ROUGH
        property vector3d earthPos: moonDisc.u ? bodies.vector3(moonDisc.u.earthPos) : Qt.vector3d(0, 0, 0)
        property real earthRadius: moonDisc.u ? moonDisc.u.earthRadius : 0
        property real lunarEclipseOn: moonDisc.u ? moonDisc.u.lunarEclipseOn : 0
        property vector3d shadowPos: moonDisc.u ? bodies.vector3(moonDisc.u.shadowPos) : Qt.vector3d(0, 0, 0)
        property vector3d shadowSunDir: moonDisc.u ? bodies.vector3(moonDisc.u.shadowSunDir) : Qt.vector3d(0, 0, 1)
        property real shadowRadius: moonDisc.u ? moonDisc.u.shadowRadius : 0
        property real shadowSunRadius: moonDisc.u ? moonDisc.u.shadowSunRadius : 0
        property Image bodyMap: moonImage
        // No halo and no rings (shaders/body.frag skips both): the ring Image holds no map and Qt binds
        // its dummy texture. Never the Moon map: OpenGL keeps a texture's filtering with the texture,
        // so a second sampler on the map would set the map's filtering too, and the scene graph can
        // keep that sampler's earlier filtering (docs/renderer.md "Other bodies").
        property vector3d haloColor: Qt.vector3d(0, 0, 0)
        property real haloAmt: 0
        property real ringInner: 0
        property real ringOuter: 0
        property Image ringMap: moonRingImage
        // No band flow (shaders/body.frag reads the map with one tap).
        property real flowAmt: 0
        property real flowTime: 0
        property vector3d vortex: Qt.vector3d(0, 0, 1)
    }
}
