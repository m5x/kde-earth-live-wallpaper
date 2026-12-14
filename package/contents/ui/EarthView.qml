// SPDX-License-Identifier: MIT
// The rendered view: the Earth as it looks now, seen through one of the built-in views (or
// custom camera parameters) and moving in one of the motion modes. Pure Qt Quick (no
// Plasma imports), so plain Qt Quick tools can load it. One ShaderEffect draws the globe
// and its atmosphere (shaders/earth.frag); it covers only the screen bounding box of the
// atmosphere shell over a black background. Three textures feed it, each loaded
// asynchronously from contents/textures/: the day map (day.jpg), the night map with the
// city lights (night.jpg) and the packed relief and ocean map (normal-specular.png). The
// globe appears only once all three are loaded and the clouds of the cloud mode are shown;
// each texture reaching Image.Ready asks the scheduler for a redraw. The cloud map (live,
// bundled or none) comes from the CloudLayer child (docs/clouds.md). With the night sky on, a
// NightSky item above the globe item adds the Milky Way, the stars, the planets and the Moon to the
// picture (NightSky.qml, SkyBodies.qml); it is loaded and drawn only from the scheduler's updates,
// the Milky Way map only once the view has been dark, the Moon map only once the Moon has been in
// view. With the constellations on too (skyLabels), the night sky also draws the constellation
// figures, names and deep-sky objects and the names of the Moon and the planets (SkyLabels.qml),
// laid out once per scheduler update. While a solar eclipse is in progress, the globe shows the
// Moon's shadow: its geometry comes from shadow.mjs for the scheduler's instant, once per scheduler
// update; during a lunar eclipse the Moon shows the Earth's shadow (shadow.mjs
// lunarShadowGeometry). The Earth & Moon view (view "earthMoon") places its own camera
// (earthmoon.mjs): the globe and the night sky follow it through the ordinary camera parameters,
// and a second ShaderEffect above the night sky draws the Moon (shaders/body.frag, the night sky's
// Moon geometry and map) at its true distance, size, phase and orientation; its map is loaded only
// in that view, where the night sky's Moon is not drawn. The star table, the Milky Way map, the
// Moon maps and the constellations' line table reaching Image.Ready each ask the scheduler for a
// redraw. The renderer's time and camera inputs
// are written only by the RedrawScheduler, which redraws when the picture has moved one device
// pixel (with the night sky on and the view dark, when a star has; with the night sky on, by day,
// when the Moon in frame has; during a solar eclipse with the shadow in frame, when the shadow has;
// in the Earth & Moon view, when that view's picture has) and stops while the view is paused. A
// change of the camera's target (place, view, camera parameters, motion) makes the camera fly to
// it, except into and out of the Earth & Moon view, which is a cut (docs/camera.md).
// JavaScript runs only when an input changes and during a camera flight, never per frame
// otherwise. See docs/renderer.md and docs/pacing.md.
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import "camera.mjs" as Camera
import "astronomy.mjs" as Astronomy
import "pacing.mjs" as Pacing
import "clouds.mjs" as Clouds
import "shadow.mjs" as Shadow
import "skybodies.mjs" as SkyBodies

Item {
    id: root

    // Built-in view (camera.mjs VIEWS): wholeEarth, closeUp, horizon, sideView,
    // sideViewMirrored, farOut, or earthMoon (camera.mjs EARTH_MOON_VIEW). Selecting a view
    // applies its camera parameters; assigning a parameter below overrides it. Changing any of
    // them on a running view flies the camera to the new values. The Earth & Moon view places its
    // own camera (earthmoon.mjs): the camera parameters, the place and the motion do not move it,
    // and entering or leaving it is a cut (docs/camera.md).
    property string view: "wholeEarth"
    readonly property var preset: Camera.viewPreset(root.view)
    readonly property bool earthMoon: root.view === Camera.EARTH_MOON_VIEW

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

    // Motion (pacing.mjs): "fixed" stays above the place, "orbit" circles at orbitSpeed
    // degrees per second (positive = east), "sun" keeps the camera sunOffset degrees east
    // of the sub-solar point. The camera latitude is the place's in every mode.
    property string motion: Pacing.DEFAULT_MOTION
    property real orbitSpeed: Pacing.DEFAULT_ORBIT_SPEED
    property real sunOffset: Pacing.DEFAULT_SUN_OFFSET
    // Frame-rate limits: at most maxFps redraws per second, at least one per maxIntervalMs.
    property real maxFps: Pacing.DEFAULT_MAX_FPS
    property real maxIntervalMs: Pacing.DEFAULT_MAX_INTERVAL_MS

    // Clock: the instant shown when the clock (re)starts, ms since the Unix epoch (NaN =
    // now), and simulated seconds per real second (0 freezes the picture). Tests use both.
    property real clockStart: NaN
    property real timeScale: 1
    // Size in device pixels used for pacing; tests override it to simulate a large screen.
    property real pixelWidth: root.width * Screen.devicePixelRatio
    property real pixelHeight: root.height * Screen.devicePixelRatio

    // Pause: request it explicitly, or let the view's visibility and window state pause it.
    // While paused nothing wakes up; resuming redraws once at the current instant.
    property bool pauseRequested: false
    readonly property bool paused: scheduler.paused
    readonly property var pauseReasons: scheduler.pauseReasons

    // Clouds (clouds.mjs): "live" (the live cloud map, with the bundled map standing in until
    // one is held), "bundled" (the bundled map, standing still) or "off" (no cloud texture).
    // Any other value acts as "live". The live maps contain modified EUMETSAT data.
    property string cloudMode: Clouds.DEFAULT_CLOUD_MODE
    // Read-only live-cloud state: whether a live map is shown, and the scheduler time (ms since
    // the Unix epoch) of the last successful check of the view's live map (NaN before).
    readonly property bool liveCloudsShown: cloudLayer.liveShown
    readonly property real liveCloudsLastCheckMs: cloudLayer.lastCheckMs
    // Test inputs: the bundled map, the live maps' base URL, the check offset within each
    // 3-hour window in ms (NaN = random) and the request time limit in real ms (NaN = the
    // defaults). The wallpaper leaves them at their defaults.
    property url bundledCloudMap: Qt.resolvedUrl("../textures/clouds.jpg")
    property string liveCloudsBaseUrl: Clouds.LIVE_BASE_URL
    property real liveCloudCheckOffsetMs: NaN
    property real liveCloudRequestTimeoutMs: NaN

    // Minute ticks for the info line: while true, the scheduler redraws at the latest on each
    // minute boundary of the clock and publishes the minute in minuteMs (ms since the Unix epoch,
    // NaN while off). Off by default and then without any cost (docs/pacing.md).
    property bool minuteTicks: false
    readonly property real minuteMs: scheduler.minuteMs

    // Night sky (docs/renderer.md "Night sky"): the stars at their true places, drawn over the
    // globe. While it is on and the view is dark, the stars' motion enters the redraw interval
    // (docs/pacing.md); off, the view draws and redraws exactly as without it, and nothing of
    // the night sky is loaded. A change takes effect with the next scheduler update.
    property bool nightSky: true
    // Test input: the Milky Way map (KTX 1.1, BC1). The wallpaper leaves it at its default.
    property url milkyWayMap: Qt.resolvedUrl("../textures/milkyway.ktx")
    // Test input: the Moon map of the night sky (docs/renderer.md "The Moon and the planets"). The
    // wallpaper leaves it at its default.
    property url skyMoonMap: Qt.resolvedUrl("../textures/moon-sky.jpg")
    // Constellations (docs/renderer.md "Constellations and deep-sky objects"): the constellation
    // figures, their names and the deep-sky objects, drawn while this and the night sky are on.
    // Off (the default), nothing of them is loaded, drawn or computed. A change takes effect with
    // the next scheduler update.
    property bool skyLabels: false

    // Solar eclipse (docs/renderer.md "Shading"): while a solar eclipse is in progress, the globe
    // shows the Moon's shadow and, while the shadow is in frame, its motion enters the redraw
    // interval (docs/pacing.md). Test input: the wallpaper leaves it true; false draws and paces
    // exactly as without the eclipse. A change takes effect with the next scheduler update.
    property bool solarEclipse: true

    // Lunar eclipse (docs/renderer.md "Lunar eclipses"): while the Earth's shadow can darken the
    // Moon, the Moon of the night sky (and of the Earth & Moon view) shows it with its reddish glow.
    // Test input: the wallpaper leaves it true; false draws the Moon without the eclipse term. A
    // change takes effect with the next scheduler update.
    property bool lunarEclipse: true

    // Debug: log frames per minute to the journal every debugLogPeriodMs (docs/pacing.md).
    property bool debugFrameCounter: false
    property int debugLogPeriodMs: 60000

    // Transition hook: redraw now and, for durationMs > 0, at the frame rate for that long.
    function boost(durationMs) {
        scheduler.boost(durationMs === undefined ? 0 : durationMs);
    }

    // The instant shown and the camera used for it, as written by the scheduler.
    readonly property date time: new Date(scheduler.timeMs)
    readonly property var cameraParams: scheduler.camera
    // Camera flight (docs/camera.md): whether the camera is flying to a changed target, and
    // the duration of the current or last flight in real milliseconds (0 before the first).
    readonly property bool flying: scheduler.flying
    readonly property real flightDurationMs: scheduler.flightDurationMs

    // True once all three textures are loaded, the clouds have been complete once since the
    // start (latched, so a later cloud mode change never hides the globe), and the globe is shown.
    readonly property bool texturesReady: dayImage.status === Image.Ready && nightImage.status === Image.Ready
        && normalSpecularImage.status === Image.Ready && cloudLayer.readyOnce
    readonly property bool ready: root.texturesReady && earthEffect.visible

    readonly property var sunDirection: {
        if (!isFinite(scheduler.timeMs))
            return Astronomy.latLonToVec(0, 0);
        const subsolar = Astronomy.subsolarOfDate(scheduler.timeMs);
        return Astronomy.latLonToVec(subsolar.lat, subsolar.lon);
    }
    // The shadow's geometry for the scheduler's instant (null with the eclipse input off as of
    // the last scheduler update) and the shader's eclipse uniforms from it.
    readonly property var shadowGeometry: priv.solarEclipseActive && isFinite(scheduler.timeMs)
        ? Shadow.shadowGeometry(scheduler.timeMs) : null
    readonly property var eclipseUniforms: Shadow.eclipseUniforms(root.shadowGeometry)
    // The Earth's shadow at the Moon for the scheduler's instant (shadow.mjs lunarShadowGeometry):
    // null with the lunar-eclipse input off as of the last scheduler update, before the first
    // update, or while no Moon is drawn (the night sky off and not the Earth & Moon view).
    readonly property var lunarShadow: priv.lunarEclipseActive && (priv.nightSkyActive || priv.earthMoonActive)
        && isFinite(scheduler.timeMs) ? Shadow.lunarShadowGeometry(scheduler.timeMs) : null
    readonly property var globeRect: root.cameraParams ? Camera.globeScreenRect(root.cameraParams, root.width, root.height)
        : ({ x: 0, y: 0, width: 0, height: 0 })
    readonly property var frame: Camera.shaderUniforms({
            params: root.cameraParams ? root.cameraParams : Camera.VIEWS.wholeEarth,
            sunDir: root.sunDirection,
            width: root.width,
            height: root.height,
            devicePixelRatio: Screen.devicePixelRatio,
            rect: root.globeRect
        })

    // The only source of the renderer's time and camera inputs (timeMs, camera). Each of
    // its updates renders exactly one frame, also when the values did not change.
    RedrawScheduler {
        id: scheduler
        objectName: "redrawScheduler"

        placeLat: root.lat
        placeLon: root.lon
        zoom: root.zoom
        pitch: root.pitch
        heading: root.heading
        tilt: root.tilt
        fov: root.fov
        shiftX: root.shiftX
        shiftY: root.shiftY
        motion: root.motion
        orbitSpeed: root.orbitSpeed
        sunOffset: root.sunOffset
        maxFps: root.maxFps
        maxIntervalMs: root.maxIntervalMs
        pixelWidth: root.pixelWidth
        pixelHeight: root.pixelHeight
        clockStart: root.clockStart
        timeScale: root.timeScale
        pauseRequested: root.pauseRequested
        minuteTicks: root.minuteTicks
        debugFrameCounter: root.debugFrameCounter
        debugLogPeriodMs: root.debugLogPeriodMs
        nightSky: root.nightSky
        solarEclipse: root.solarEclipse
        earthMoon: root.earthMoon

        // One frame per update. The night sky, the constellations, the eclipses and the Earth &
        // Moon view's Moon follow the nightSky, skyLabels, solarEclipse, lunarEclipse and view inputs
        // only here, so a change while paused draws nothing until the next update.
        onFrameRequested: {
            priv.solarEclipseActive = root.solarEclipse;
            priv.lunarEclipseActive = root.lunarEclipse;
            priv.nightSkyActive = root.nightSky;
            priv.skyLabelsActive = root.skyLabels;
            priv.earthMoonActive = scheduler.earthMoonActive;
            root.updateViewMoon();
            earthEffect.update();
            if (nightSkyLoader.item)
                (nightSkyLoader.item as NightSky).update();
            viewMoon.update();
        }
    }

    QtObject {
        id: priv

        // The nightSky input as of the last scheduler update: whether the NightSky item exists.
        property bool nightSkyActive: false
        // The skyLabels input as of the last scheduler update: whether the night sky's SkyLabels
        // item exists (with the night sky on).
        property bool skyLabelsActive: false
        // The solarEclipse input as of the last scheduler update: whether the shadow is computed.
        property bool solarEclipseActive: false
        // The lunarEclipse input as of the last scheduler update: whether the Earth's shadow at the
        // Moon is computed.
        property bool lunarEclipseActive: false
        // Whether the last scheduler update showed the Earth & Moon view: the view's Moon map is
        // loaded and its Moon drawn only then.
        property bool earthMoonActive: false
        // The view's Moon as of the last scheduler update (skybodies.mjs skyMoon for the view's
        // camera; null outside the view) and whether it is drawn (in frame with its map loaded).
        property var viewMoon: null
        property bool viewMoonShown: false
        // The Moon map's failure has been logged (once per map).
        property bool viewMoonErrorLogged: false
    }

    // The view's Moon for the scheduler's instant and camera, once per scheduler update: computed
    // only in the Earth & Moon view, drawn once its map is loaded and the disc is in frame.
    function updateViewMoon() {
        if (!(priv.earthMoonActive && isFinite(scheduler.timeMs) && root.cameraParams && root.width > 0 && root.height > 0)) {
            priv.viewMoon = null;
            priv.viewMoonShown = false;
            return;
        }
        const moon = SkyBodies.skyMoon({
            camera: root.cameraParams,
            width: root.width,
            height: root.height,
            devicePixelRatio: Screen.devicePixelRatio > 0 ? Screen.devicePixelRatio : 1,
            timeMs: scheduler.timeMs,
            sunDirection: root.sunDirection,
            lunarShadow: root.lunarShadow
        });
        priv.viewMoon = moon;
        priv.viewMoonShown = moon.inFrame && moon.uniforms !== null && moon.rect.width > 0 && moon.rect.height > 0
            && viewMoonImage.status === Image.Ready;
    }

    onWidthChanged: scheduler.boost(0)
    onCloudModeChanged: scheduler.boost(0)
    onSkyLabelsChanged: scheduler.boost(0)
    onHeightChanged: scheduler.boost(0)

    function vector3(v) {
        return Qt.vector3d(v.x, v.y, v.z);
    }

    Rectangle {
        anchors.fill: parent
        color: "black"
    }

    // The texture sources (invisible): day map, night map, and the packed map with the
    // normal map's x and y in red and green and the ocean mask in blue. Each loads
    // asynchronously; reaching Image.Ready requests one redraw through the scheduler.
    Image {
        id: dayImage
        objectName: "dayMapImage"
        visible: false
        source: Qt.resolvedUrl("../textures/day.jpg")
        mipmap: true
        smooth: true
        asynchronous: true
        onStatusChanged: if (status === Image.Ready) scheduler.boost(0)
    }

    Image {
        id: nightImage
        objectName: "nightMapImage"
        visible: false
        source: Qt.resolvedUrl("../textures/night.jpg")
        mipmap: true
        smooth: true
        asynchronous: true
        onStatusChanged: if (status === Image.Ready) scheduler.boost(0)
    }

    Image {
        id: normalSpecularImage
        objectName: "normalSpecularImage"
        visible: false
        source: Qt.resolvedUrl("../textures/normal-specular.png")
        mipmap: true
        smooth: true
        asynchronous: true
        onStatusChanged: if (status === Image.Ready) scheduler.boost(0)
    }

    // The cloud map and the view's live-cloud agent. A new map shown asks for one redraw.
    CloudLayer {
        id: cloudLayer
        objectName: "cloudLayer"

        redrawScheduler: scheduler
        mode: root.cloudMode
        bundledMap: root.bundledCloudMap
        baseUrl: root.liveCloudsBaseUrl
        // The Earth & Moon view's own camera sets the resolution there (well below CLOSE_ZOOM).
        zoom: priv.earthMoonActive && root.cameraParams ? root.cameraParams.zoom : root.zoom
        checkOffsetMs: root.liveCloudCheckOffsetMs
        requestTimeoutMs: root.liveCloudRequestTimeoutMs

        onMapShown: scheduler.boost(0)
    }

    ShaderEffect {
        id: earthEffect
        objectName: "earthEffect"

        x: root.globeRect.x
        y: root.globeRect.y
        width: root.globeRect.width
        height: root.globeRect.height
        visible: root.globeRect.width > 0 && root.globeRect.height > 0 && root.texturesReady
        blending: false
        fragmentShader: Qt.resolvedUrl("../shaders/earth.frag.qsb")

        property Image dayMap: dayImage
        property vector2d dayTexSize: Qt.vector2d(Math.max(dayImage.sourceSize.width, 1), Math.max(dayImage.sourceSize.height, 1))
        property Image nightMap: nightImage
        property vector2d nightTexSize: Qt.vector2d(Math.max(nightImage.sourceSize.width, 1), Math.max(nightImage.sourceSize.height, 1))
        property Image normalSpecularMap: normalSpecularImage
        property vector2d normalTexSize: Qt.vector2d(Math.max(normalSpecularImage.sourceSize.width, 1),
            Math.max(normalSpecularImage.sourceSize.height, 1))
        property vector3d camPos: root.vector3(root.frame.camPos)
        property vector3d camForward: root.vector3(root.frame.camForward)
        property vector3d camRight: root.vector3(root.frame.camRight)
        property vector3d camUp: root.vector3(root.frame.camUp)
        property vector4d planeMap: Qt.vector4d(root.frame.planeMap.x, root.frame.planeMap.y, root.frame.planeMap.z, root.frame.planeMap.w)
        property real planePerPixel: root.frame.planePerPixel
        property vector3d sunDir: root.vector3(root.frame.sunDir)
        property Image cloudMap: cloudLayer.front
        property vector2d cloudTexSize: Qt.vector2d(Math.max(cloudLayer.front.sourceSize.width, 1),
            Math.max(cloudLayer.front.sourceSize.height, 1))
        property real cloudsOn: cloudLayer.cloudsOn ? 1 : 0
        property vector3d moonPos: root.vector3(root.eclipseUniforms.moonPos)
        property vector3d sunPos: root.vector3(root.eclipseUniforms.sunPos)
        property real sunRadius: root.eclipseUniforms.sunRadius
        property real eclipseOn: root.eclipseUniforms.eclipseOn
        property real eclipseCos: root.eclipseUniforms.eclipseCos
    }

    // The night sky over the globe (NightSky.qml), loaded only while the night sky is on as of
    // the last scheduler update. Its star table, its Milky Way map, its Moon map and its
    // constellations' line table reaching Image.Ready each ask for one update.
    Loader {
        id: nightSkyLoader
        objectName: "nightSkyLoader"

        anchors.fill: parent
        active: priv.nightSkyActive
        sourceComponent: NightSky {
            objectName: "nightSky"

            timeMs: scheduler.timeMs
            cameraParams: root.cameraParams
            sunDirection: root.sunDirection
            devicePixelRatio: Screen.devicePixelRatio
            globeShown: root.texturesReady
            milkyWayMap: root.milkyWayMap
            moonMap: root.skyMoonMap
            labelsOn: priv.skyLabelsActive
            lunarShadow: root.lunarShadow
            moonSuppressed: priv.earthMoonActive

            onLoaded: scheduler.boost(0)
            onMilkyWayReady: scheduler.boost(0)
            onMoonMapReady: scheduler.boost(0)
        }
    }

    // The Earth & Moon view's Moon map (EarthView.skyMoonMap, the night sky's Moon map), loaded only
    // while the last scheduler update showed that view and released on leaving it. Reaching
    // Image.Ready asks for one update; a failure logs one warning and the view shows no Moon. Reads
    // its status directly (a binding on it may not have been re-evaluated yet in this handler).
    Image {
        id: viewMoonImage
        objectName: "viewMoonImage"
        visible: false
        source: priv.earthMoonActive ? root.skyMoonMap : ""
        mipmap: true
        smooth: true
        asynchronous: true
        onSourceChanged: priv.viewMoonErrorLogged = false
        onStatusChanged: {
            if (viewMoonImage.status === Image.Ready) {
                scheduler.boost(0);
            } else if (viewMoonImage.status === Image.Error && !priv.viewMoonErrorLogged) {
                priv.viewMoonErrorLogged = true;
                console.warn("EarthView: the Moon map failed to load: " + viewMoonImage.source);
            }
        }
    }

    // The Earth & Moon view's Moon (shaders/body.frag): its true place, size, phase and orientation
    // for the view's camera (skybodies.mjs skyMoon, the night sky's Moon geometry) and the Earth's
    // shadow during a lunar eclipse. Declared after the night sky, so its disc covers the stars,
    // the planets and the constellations behind it; transparent outside the disc. Drawn only from
    // the scheduler's updates (latched in updateViewMoon()).
    ShaderEffect {
        id: viewMoon
        objectName: "viewMoon"

        readonly property var u: priv.viewMoon && priv.viewMoon.uniforms ? priv.viewMoon.uniforms : null

        x: priv.viewMoon ? priv.viewMoon.rect.x : 0
        y: priv.viewMoon ? priv.viewMoon.rect.y : 0
        width: priv.viewMoon ? priv.viewMoon.rect.width : 0
        height: priv.viewMoon ? priv.viewMoon.rect.height : 0
        visible: priv.viewMoonShown && viewMoon.u !== null
        blending: true
        fragmentShader: Qt.resolvedUrl("../shaders/body.frag.qsb")

        property vector3d camPos: viewMoon.u ? root.vector3(viewMoon.u.camPos) : Qt.vector3d(0, 0, 10)
        property vector3d camForward: viewMoon.u ? root.vector3(viewMoon.u.camForward) : Qt.vector3d(0, 0, 0)
        property vector3d camRight: viewMoon.u ? root.vector3(viewMoon.u.camRight) : Qt.vector3d(0, 0, 0)
        property vector3d camUp: viewMoon.u ? root.vector3(viewMoon.u.camUp) : Qt.vector3d(0, 0, 0)
        property vector4d planeMap: viewMoon.u ? Qt.vector4d(viewMoon.u.planeMap.x, viewMoon.u.planeMap.y, viewMoon.u.planeMap.z,
            viewMoon.u.planeMap.w) : Qt.vector4d(0, 0, 1, 1)
        property real planePerPixel: viewMoon.u ? viewMoon.u.planePerPixel : 1
        property vector3d sunDir: viewMoon.u ? root.vector3(viewMoon.u.sunDir) : Qt.vector3d(1, 0, 0)
        property vector2d mapTexSize: Qt.vector2d(Math.max(viewMoonImage.sourceSize.width, 1), Math.max(viewMoonImage.sourceSize.height, 1))
        property vector3d ambient: Qt.vector3d(SkyBodies.MOON_AMBIENT[0], SkyBodies.MOON_AMBIENT[1], SkyBodies.MOON_AMBIENT[2])
        property real rough: SkyBodies.MOON_ROUGH
        property vector3d earthPos: viewMoon.u ? root.vector3(viewMoon.u.earthPos) : Qt.vector3d(0, 0, 0)
        property real earthRadius: viewMoon.u ? viewMoon.u.earthRadius : 0
        property real lunarEclipseOn: viewMoon.u ? viewMoon.u.lunarEclipseOn : 0
        property vector3d shadowPos: viewMoon.u ? root.vector3(viewMoon.u.shadowPos) : Qt.vector3d(0, 0, 0)
        property vector3d shadowSunDir: viewMoon.u ? root.vector3(viewMoon.u.shadowSunDir) : Qt.vector3d(0, 0, 1)
        property real shadowRadius: viewMoon.u ? viewMoon.u.shadowRadius : 0
        property real shadowSunRadius: viewMoon.u ? viewMoon.u.shadowSunRadius : 0
        property Image bodyMap: viewMoonImage
    }
}
