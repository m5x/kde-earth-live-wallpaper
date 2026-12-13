// SPDX-License-Identifier: MIT
// The rendered view: the Earth as it looks at `time`, seen through one of the built-in
// views (or custom camera parameters). Pure Qt Quick (no Plasma imports), so plain Qt
// Quick tools can load it. One ShaderEffect draws the globe (shaders/earth.frag); it
// covers only the globe's screen bounding box over a black background. JavaScript runs
// only when an input changes, never per frame. See docs/renderer.md.
import QtQuick
import QtQuick.Window
import "camera.mjs" as Camera
import "astronomy.mjs" as Astronomy

Item {
    id: root

    // The instant shown. The default is the creation time; this is the renderer's only
    // clock read. Assign it to show another instant.
    property date time: new Date()

    // Built-in view (camera.mjs VIEWS): wholeEarth, closeUp, horizon, sideView,
    // sideViewMirrored, farOut. Selecting a view applies its camera parameters; assigning
    // a parameter below overrides it.
    property string view: "wholeEarth"
    readonly property var preset: Camera.viewPreset(root.view)

    // Place under the camera, degrees (upstream's default place).
    property real lat: 28
    property real lon: 10
    // Camera parameters (upstream's names; shiftX/shiftY are upstream's x/y).
    property real zoom: root.preset.zoom
    property real pitch: root.preset.pitch
    property real heading: root.preset.heading
    property real tilt: root.preset.tilt
    property real fov: root.preset.fov
    property real shiftX: root.preset.shiftX
    property real shiftY: root.preset.shiftY

    // True once the day map is loaded and the globe is shown.
    readonly property bool ready: dayImage.status === Image.Ready && earthEffect.visible

    readonly property var cameraParams: ({
            lat: root.lat,
            lon: root.lon,
            zoom: root.zoom,
            pitch: root.pitch,
            heading: root.heading,
            tilt: root.tilt,
            fov: root.fov,
            shiftX: root.shiftX,
            shiftY: root.shiftY
        })
    readonly property var sunDirection: {
        const subsolar = Astronomy.subsolarOfDate(root.time.getTime());
        return Astronomy.latLonToVec(subsolar.lat, subsolar.lon);
    }
    readonly property var globeRect: Camera.globeScreenRect(root.cameraParams, root.width, root.height)
    readonly property var frame: Camera.shaderUniforms({
            params: root.cameraParams,
            sunDir: root.sunDirection,
            width: root.width,
            height: root.height,
            devicePixelRatio: Screen.devicePixelRatio,
            rect: root.globeRect
        })

    function vector3(v) {
        return Qt.vector3d(v.x, v.y, v.z);
    }

    Rectangle {
        anchors.fill: parent
        color: "black"
    }

    // The day map as a texture source; only the day map is loaded.
    Image {
        id: dayImage
        objectName: "dayMapImage"
        visible: false
        source: Qt.resolvedUrl("../textures/day.jpg")
        mipmap: true
        smooth: true
        asynchronous: true
    }

    ShaderEffect {
        id: earthEffect
        objectName: "earthEffect"

        x: root.globeRect.x
        y: root.globeRect.y
        width: root.globeRect.width
        height: root.globeRect.height
        visible: root.globeRect.width > 0 && root.globeRect.height > 0 && dayImage.status === Image.Ready
        blending: false
        fragmentShader: Qt.resolvedUrl("../shaders/earth.frag.qsb")

        property Image dayMap: dayImage
        property vector2d dayTexSize: Qt.vector2d(Math.max(dayImage.sourceSize.width, 1), Math.max(dayImage.sourceSize.height, 1))
        property vector3d camPos: root.vector3(root.frame.camPos)
        property vector3d camForward: root.vector3(root.frame.camForward)
        property vector3d camRight: root.vector3(root.frame.camRight)
        property vector3d camUp: root.vector3(root.frame.camUp)
        property vector4d planeMap: Qt.vector4d(root.frame.planeMap.x, root.frame.planeMap.y, root.frame.planeMap.z, root.frame.planeMap.w)
        property real planePerPixel: root.frame.planePerPixel
        property vector3d sunDir: root.vector3(root.frame.sunDir)
    }
}
