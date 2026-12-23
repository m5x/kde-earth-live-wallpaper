// SPDX-License-Identifier: MIT
// The International Space Station's model in the two ISS views: NASA's model as a mesh of triangles in a
// data texture (../textures/iss-model.png, ../data/iss-model.mjs), drawn by one opaque ShaderEffect
// (shaders/issmodel.vert, shaders/issmodel.frag) with its solar arrays turned to the Sun, in a layer of
// its own with a depth buffer and four samples a pixel. Joints, light, camera and the layer's rectangle
// come from iss.mjs.
//
// What it draws changes only in update(), which the owner calls on each scheduler update
// (RedrawScheduler.frameRequested) after the inputs have changed, and with the item's size: it owns no
// timer, animation, clock read or change handler for its inputs. A change inside a layer costs the window
// a second frame, so an update draws a new pose of the arrays and the light only when it is due
// (priv.poseDue, docs/decisions.md "ISS"); every other update leaves the picture as it is. The owner asks
// for one update (RedrawScheduler.boost(0)) on loaded(). See docs/renderer.md "The space station's model".
pragma ComponentBehavior: Bound

import QtQuick
import "iss.mjs" as Iss
import "../data/iss-model.mjs" as Mesh

Item {
    id: station

    objectName: "issModel"

    // --- Inputs -----------------------------------------------------------------------------

    // The orbit shown (sgp4.mjs initOrbit(), null for none), the instant (ms since the Unix epoch), the
    // ISS view ("issChase" or "issAbove"; anything else draws nothing) and the device pixels per item
    // pixel. Another orbit or view drops the pose drawn with the next update.
    property var orbit: null
    property real timeMs: NaN
    property string view: ""
    property real devicePixelRatio: 1

    // Test inputs: another table in the form of data/iss-model.mjs, and its number of triangles.
    property url tableSource: Qt.resolvedUrl("../textures/iss-model.png")
    property int triangles: Mesh.TRIANGLES

    // --- State --------------------------------------------------------------------------------

    // True once the table is loaded.
    readonly property bool ready: tableImage.status === Image.Ready
    // Emitted once, when the table is loaded (also when it was ready at creation).
    signal loaded()
    // As of the last update: whether the station is drawn, the instant of the pose drawn (NaN for none),
    // and how many poses have been drawn.
    readonly property bool shown: priv.shown
    readonly property real poseMs: priv.pose === null ? NaN : priv.pose.timeMs
    readonly property int poseCount: priv.poseCount

    // Called on each scheduler update, after the inputs have changed.
    function update() {
        const usable = station.ready && station.orbit !== null && isFinite(station.timeMs) && Object.keys(Iss.ISS_VIEWS).indexOf(station.view) >= 0;
        const place = usable ? Iss.stationShown(station.orbit, station.timeMs) : null;
        if (place === null) {
            priv.shown = false;
            priv.pose = null;
            return;
        }
        const sunDirection = Iss.sunDirection(station.timeMs), lit = Iss.sunlit(place.pos, sunDirection);
        priv.dpr = station.devicePixelRatio > 0 ? station.devicePixelRatio : 1;
        if (priv.poseDue(lit)) {
            const sun = Iss.toModelFrame(Iss.localFrame(place), sunDirection);
            const camera = Iss.modelCamera(station.view), distance = Math.hypot(camera.eye.x, camera.eye.y, camera.eye.z);
            const toCamera = { x: camera.eye.x / distance, y: camera.eye.y / distance, z: camera.eye.z / distance };
            priv.pose = {
                orbit: station.orbit,
                view: station.view,
                timeMs: station.timeMs,
                lit: lit,
                sun: sun,
                camera: camera,
                toCamera: toCamera,
                joints: Iss.jointMatrices(sun, Mesh.WINGS),
                light: Iss.stationLight(sun, toCamera, lit)
            };
            priv.poseCount += 1;
        }
        priv.shown = true;
    }

    // Reads the image's status directly: in its onStatusChanged handler the ready binding may not have
    // been re-evaluated yet.
    function notifyLoaded() {
        if (tableImage.status === Image.Ready && !priv.loadedSent) {
            priv.loadedSent = true;
            station.loaded();
        }
    }

    function vector3(v) {
        return Qt.vector3d(v.x, v.y, v.z);
    }

    // The turn of a joint in the pose drawn.
    function joint(index) {
        return priv.pose === null ? Qt.matrix4x4() : Qt.matrix4x4(priv.pose.joints[index]);
    }

    Component.onCompleted: station.notifyLoaded()

    QtObject {
        id: priv

        // The clock time a pose is kept, in which a wing moves by about one pixel of a 4K screen, and the
        // change of the Sun's share that ends it earlier.
        readonly property var poseStepMs: ({ issChase: 2700, issAbove: 4700 })
        readonly property real poseLitStep: 0.02

        property bool loadedSent: false
        property bool shown: false
        property real dpr: 1
        property int poseCount: 0
        // The pose drawn, null for none.
        property var pose: null

        // Whether the update at the owner's instant, with the Sun's share lit, draws a new pose. A clock
        // set back counts by its distance.
        function poseDue(lit) {
            const held = priv.pose;
            return held === null || held.view !== station.view || !priv.sameOrbit(held.orbit, station.orbit)
                || Math.abs(station.timeMs - held.timeMs) >= priv.poseStepMs[station.view]
                || Math.abs(lit - held.lit) > priv.poseLitStep;
        }

        // Whether two orbits are of the same elements: an owner may initialise the orbit anew for each
        // update.
        function sameOrbit(a, b) {
            return a === b || Object.keys(a).every(key => a[key] === b[key]);
        }

        // The model's camera for the pose drawn, and its picture in the item: the rectangle of the layer
        // and the focal length, from the item's size.
        readonly property var camera: priv.pose === null ? Iss.modelCamera("issChase") : priv.pose.camera
        readonly property var rect: priv.pose === null ? ({ x: 0, y: 0, width: 0, height: 0 })
            : Iss.modelRect(priv.pose.view, Mesh.MODEL_BOX[priv.pose.view], station.width, station.height, priv.dpr)
        readonly property real focal: priv.pose === null ? 1 : Iss.viewFocal(priv.pose.view, station.width, station.height)
    }

    // The table (invisible): RGB8 data, sampled with nearest filtering and no mipmaps.
    Image {
        id: tableImage
        objectName: "issModelTable"

        visible: false
        source: station.tableSource
        smooth: false
        mipmap: false
        asynchronous: true
        onStatusChanged: station.notifyLoaded()
    }

    // The layer: one texel per device pixel. It holds exactly one item, because two items do not sort
    // their triangles against each other.
    Item {
        id: modelLayer
        objectName: "issModelLayer"

        x: priv.rect.x
        y: priv.rect.y
        width: priv.rect.width
        height: priv.rect.height
        visible: priv.shown && modelLayer.width > 0 && modelLayer.height > 0
        layer.enabled: true
        layer.samples: 4
        layer.textureSize: Qt.size(Math.round(modelLayer.width * priv.dpr), Math.round(modelLayer.height * priv.dpr))

        ShaderEffect {
            id: modelMesh
            objectName: "issModelMesh"

            anchors.fill: parent
            blending: false
            // With the mesh's vertex order this drops the triangles seen from behind.
            cullMode: ShaderEffect.FrontFaceCulling
            supportsAtlasTextures: false
            mesh: GridMesh {
                resolution: Qt.size(3 * station.triangles - 1, 1)
            }
            vertexShader: Qt.resolvedUrl("../shaders/issmodel.vert.qsb")
            fragmentShader: Qt.resolvedUrl("../shaders/issmodel.frag.qsb")

            property matrix4x4 alphaTurn: station.joint(1)
            property matrix4x4 wing0: station.joint(2)
            property matrix4x4 wing1: station.joint(3)
            property matrix4x4 wing2: station.joint(4)
            property matrix4x4 wing3: station.joint(5)
            property matrix4x4 wing4: station.joint(7)
            property matrix4x4 wing5: station.joint(8)
            property matrix4x4 wing6: station.joint(9)
            property matrix4x4 wing7: station.joint(10)
            property vector3d eye: station.vector3(priv.camera.eye)
            property vector3d camForward: station.vector3(priv.camera.forward)
            property vector3d camRight: station.vector3(priv.camera.right)
            property vector3d camUp: station.vector3(priv.camera.up)
            property vector2d centre: Qt.vector2d(station.width / 2 - priv.rect.x, station.height / 2 - priv.rect.y)
            property real focal: priv.focal
            property real radius: Mesh.MODEL_RADIUS
            property vector2d tableSize: Qt.vector2d(Math.max(tableImage.sourceSize.width, 1), Math.max(tableImage.sourceSize.height, 1))
            property real trianglesPerRow: Mesh.TRIANGLES_PER_ROW
            property real coordinateRange: Mesh.COORDINATE_RANGE
            property real triangles: station.triangles
            property vector3d sunDir: priv.pose === null ? Qt.vector3d(0, 1, 0) : station.vector3(priv.pose.sun)
            property vector3d toCamera: priv.pose === null ? Qt.vector3d(0, 1, 0) : station.vector3(priv.pose.toCamera)
            property vector4d light: priv.pose === null ? Qt.vector4d(0, 0, 0, 0)
                : Qt.vector4d(priv.pose.light.sun, priv.pose.light.fill, priv.pose.light.earth, priv.pose.light.camera)
            property Image table: tableImage
        }
    }
}
