// SPDX-License-Identifier: MIT
// The rendered view: the Earth as it looks now, seen through one of the built-in views (or
// custom camera parameters) and moving in one of the motion modes. Pure Qt Quick (no
// Plasma imports), so plain Qt Quick tools can load it. One ShaderEffect draws the globe
// and its atmosphere (shaders/earth.frag); it covers only the screen bounding box of the
// atmosphere shell over a black background. Three textures feed it, each loaded
// asynchronously from contents/textures/: the day map (day.ktx) and the night map with the
// city lights in linear light (night-linear.ktx), each a packed BC1 pyramid of 8192x4096 texels and
// its smaller levels, and the relief and water map (relief-water.ktx), a packed BC3 pyramid of 4096x2048
// texels and its smaller levels, whose alpha says where the Sun is reflected; the ReliefMap child holds it.
// The globe appears only once all three are loaded and the clouds of the cloud mode are shown, at the start and again on each
// return from another body; each texture reaching Image.Ready asks the scheduler for a redraw. The cloud map (live,
// bundled or none) comes from the CloudLayer child, which loads it outside the window; only the scheduler's updates commit
// it, so a new map and a change of the cloud mode each show with one update, and none while the view is paused
// (docs/clouds.md). With detail tiles on (detailTiles; off here), close views draw tiles of the full-resolution
// day and night maps, which bring the water too (DetailTiles.qml). Beside them the small relief and water map
// (relief-water-coarse.ktx, 1536x768) is held in place of the fine one: first the tiles' folder is looked into, then
// the small picture loads, an update draws it and releases the fine one, and once a frame has given that one up the
// tiles are requested. The way back: an update releases the tiles, after a frame the next one requests the fine
// picture, and one more draws it and releases the small one (docs/pacing.md "The detail window"). With the night sky on, a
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
// Another body (body: the Moon or a planet) is drawn instead of the Earth by a second globe item,
// bodyEffect (shaders/body.frag, one ShaderEffect sized to the body's bounding box, above the night
// sky) with the body's map from contents/textures/planets/ (and Saturn's ring strip). Only the shown
// body's maps are held: a change of the body is a cut in two phases, latched by a scheduler update:
// every map source is cleared (the Earth's maps with either relief picture and its cloud map, or the body's), one frame without
// a globe is drawn, and only after that frame has been synchronised and swapped are the new body's
// maps requested. With another body the clouds, the city lights, the eclipses' terms, the night
// sky's Moon and planets and the Earth & Moon view are off (a view earthMoon acts as wholeEarth);
// the stars and the Milky Way stay in the Earth's orientation (docs/renderer.md "Other bodies").
// The Sun (body "sun") is drawn by a third item, sunEffect (shaders/sun.frag, one ShaderEffect
// sized to the corona's bounding box of 3.2 solar radii, above the night sky, blended with
// upstream's alpha): a camera-facing disc with limb darkening and the granulation, whose phase
// follows the scheduler's instant, and the corona. It holds no map; with the live image on
// (sunLiveImage) it shows NASA's latest SDO picture of the disc instead, fetched and read by the
// SunImageLayer child (docs/sun-image.md), held only while the Sun is shown. With the Sun the
// Earth-only parts are off as for another body, the night sky is always "day" (bright stars only,
// no Milky Way) and, while the procedural disc is drawn, the granulation enters the redraw interval
// (docs/renderer.md "The Sun").
// With the auroras on (auroras; off here, the wallpaper passes its Auroras entry), the AuroraLayer child
// fetches NOAA's OVATION aurora forecast while the Earth's maps are requested and holds its grid
// picture, committed only by the scheduler's updates (docs/aurora-data.md). The globe's effect draws
// the auroras from the committed grid while the auroras are on, a fresh grid with a cell of at least
// 4 % is committed and the Earth is shown, also in the Earth & Moon view (aurora.mjs auroraUniforms,
// latched with each scheduler update; docs/renderer.md "Auroras").
// With the station on (iss; off here, the wallpaper passes its Iss entry) or an ISS view chosen
// (issWanted), the IssOrbit child fetches the ISS's orbit from CelesTrak while the Earth is shown and
// holds its elements (issElements), committed only by the scheduler's updates (docs/iss-data.md). With iss on, the Earth drawn and elements young
// enough for the instant (iss.mjs orbitInAge), an IssLayer item above the night sky and the Earth & Moon
// view's Moon draws the station's marker with its label and, with issPath, its path; it is loaded only
// then. Each update sets the orbit shown first, then the layer, then the night sky, whose names keep clear
// of the marker and its label; the scheduler reads the same orbit, so that the marker's motion enters the
// redraw interval (docs/renderer.md "The space station's marker, label and path").
// The two ISS views (views "issChase" and "issAbove", only with the Earth) fly with the station: the
// scheduler places their cameras (iss.mjs issViewParams), entering, leaving and changing between them is
// a cut, and the IssModel item, loaded only there, draws the station itself above everything else, without
// a marker or a label; only "issAbove" draws the path. They need an orbit whatever iss says (issWanted).
// Each scheduler update first latches the body, then commits the elements, then chooses the orbit the
// view flies (iss.mjs viewOrbit, onAboutToUpdate): the live one, or, after a failed request, with elements
// too old, or after 2 s without any, the fallback orbit (issLive tells which). Until then the scheduler
// waits and the picture before stays. The clouds follow the rule of all views, by the camera's zoom and fineClouds, and nothing of
// them is released on entering. The update that shows the view creates the model, unless detail tiles released by it or
// shortly before still have their textures: then the model comes with one more update, after the frame that gives them up
// (docs/camera.md "The ISS views").
// With the info line (minuteTicks) and iss on, each update of the Earth asks isspasses.mjs passWatch for the
// station's next visible pass over the place (issPass), which searches only when something relevant changed.
// With the detail tiles wanted (detailTiles, off by default) and their folder given, close views
// of the Earth draw the 2×2 tiles of NASA's full-resolution day and night maps around the ground in view over
// the 8K maps: the DetailTiles child loads and holds them, and only the scheduler's updates commit them
// (docs/renderer.md "The detail window").
// JavaScript runs only when an input changes and during a camera flight, never per frame
// otherwise. See docs/renderer.md and docs/pacing.md.
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import "camera.mjs" as Camera
import "astronomy.mjs" as Astronomy
import "pacing.mjs" as Pacing
import "clouds.mjs" as Clouds
import "cloudpack.mjs" as CloudPack
import "detail.mjs" as Detail
import "shadow.mjs" as Shadow
import "skybodies.mjs" as SkyBodies
import "bodylook.mjs" as BodyLook
import "sunimage.mjs" as SunImage
import "aurora.mjs" as Aurora
import "issorbit.mjs" as OrbitAgent
import "iss.mjs" as Iss
import "isspasses.mjs" as IssPasses

Item {
    id: root

    // Built-in view (camera.mjs VIEWS): wholeEarth, closeUp, horizon, sideView,
    // sideViewMirrored, farOut, or earthMoon (camera.mjs EARTH_MOON_VIEW). Selecting a view
    // applies its camera parameters; assigning a parameter below overrides it. Changing any of
    // them on a running view flies the camera to the new values. The Earth & Moon view places its
    // own camera (earthmoon.mjs): the camera parameters, the place and the motion do not move it,
    // and entering or leaving it is a cut (docs/camera.md). So do the ISS views, issChase and issAbove
    // (camera.mjs ISS_VIEW_IDS), which fly with the space station.
    property string view: "wholeEarth"
    readonly property var preset: Camera.viewPreset(root.view)
    // The Earth & Moon view is shown only with the Earth; with another body the view earthMoon acts
    // as wholeEarth (its preset is wholeEarth's).
    readonly property bool earthMoon: root.view === Camera.EARTH_MOON_VIEW && root.effectiveBody === "earth"
    // The ISS view chosen, "" for none. They too exist only with the Earth: with another body they act as
    // wholeEarth. And the one drawn, as of the last scheduler update.
    readonly property string issView: Camera.ISS_VIEW_IDS.indexOf(root.view) >= 0 && root.effectiveBody === "earth" ? root.view : ""
    readonly property string shownIssView: priv.shownIssView

    // The body shown (config.mjs CONFIG_BODIES): "earth" (the default), "moon", "mercury", "venus",
    // "mars", "jupiter", "saturn", "uranus", "neptune" or "sun"; any other value acts as "earth".
    // Another body is drawn by bodyEffect with its own map; the zoom is multiplied by its fit
    // (bodylook.mjs: Saturn 0.5, so that its rings fit), and "sun" and the pacing use its rotation
    // and sub-solar point. The Sun is drawn by sunEffect without a map, with the motions "fixed" and
    // "orbit" only. A change takes effect with the next scheduler update, as a cut in two phases (see
    // the header).
    property string body: "earth"
    readonly property string effectiveBody: scheduler.effectiveBody
    // The body drawn as of the last scheduler update, and whether its maps are requested (false in
    // the frame without a globe of a body change).
    readonly property string shownBody: priv.body
    readonly property bool bodySwitchPending: priv.switchPending
    // Test inputs: the Earth's maps and the base URL of the body maps (a directory URL ending in
    // "/", holding <body>.jpg and saturn-ring.png). The wallpaper leaves them at their defaults. A
    // map whose file ends in ".ktx" is a packed pyramid (tools/bc1.mjs), whose day texels the GPU decodes
    // from sRGB and whose alpha holds the relief map's water; any other file is an ordinary picture of the
    // map, sRGB by day, linear light by night, and with the relief map's water in blue.
    property url dayMap: Qt.resolvedUrl("../textures/day.ktx")
    property url nightMap: Qt.resolvedUrl("../textures/night-linear.ktx")
    property url normalSpecularMap: Qt.resolvedUrl("../textures/relief-water.ktx")
    // The small relief and water map, held in place of normalSpecularMap while detail tiles are (ReliefMap.qml). A
    // map given in place of the shipped one stands for both.
    property url coarseReliefMap: root.normalSpecularMap.toString() === Qt.resolvedUrl("../textures/relief-water.ktx").toString()
        ? Qt.resolvedUrl("../textures/relief-water-coarse.ktx") : root.normalSpecularMap
    property url bodyMapBase: Qt.resolvedUrl("../textures/planets/")
    // The detail tiles (docs/renderer.md "The detail window"): with this on and detailTileBase naming their
    // folder (a directory URL ending in "/"; "" for none; the path may hold any character, and its "#", "?" and
    // "%" are percent-encoded in the URL), close views of the Earth draw NASA's full-resolution maps around the
    // ground in view. Off by default; the wallpaper sets both from its DetailTiles entry and the installed detail
    // pack. A change takes effect with the next scheduler update, which it asks for, and makes a folder that could
    // not be used be tried again.
    property bool detailTiles: false
    property url detailTileBase: ""
    // Read-only, changed only by the scheduler's updates: whether a complete window is drawn, and the tiles
    // drawn: west column (0 begins at 180° W), width in columns, north row (0 begins at 90° N), and 1, or
    // all 0 without any.
    readonly property bool detailShown: detailLayer.complete
    readonly property vector4d detailWindow: detailLayer.shownWindow
    // A local picture of the Sun's disc for sunEffect (a test input; the wallpaper leaves it empty):
    // read only while the Sun's maps are requested, its disc found by the limb rule (sunimage.mjs) and
    // shown like the live image, without any request. While it is set the live image is not requested.
    property url sunImage: ""
    // The disc of the picture of the Sun shown (sunimage.mjs discOfRow: { center: [u, v], radius,
    // maxV, plausible, width, height }); radius 0 while the procedural disc is drawn.
    readonly property var sunImageDisc: sunLayer.disc

    // NASA's live image of the Sun (docs/sun-image.md): with the Sun shown and this on, the latest SDO
    // picture replaces the procedural disc once loaded; one conditional GET per check interval
    // (sunCheckIntervalMin minutes: 30, 60 or 180, anything else 30). Off by default here, so that a
    // bare EarthView never contacts the server; the wallpaper passes the configuration (on by
    // default). The picture's GPU texture is held only while the Sun is shown with it.
    property bool sunLiveImage: false
    property int sunCheckIntervalMin: SunImage.DEFAULT_CHECK_INTERVAL_MIN
    // Read-only live-image state: whether a live image is shown, and the scheduler time (ms since the
    // Unix epoch) of the last successful check (NaN before).
    readonly property bool sunLiveImageShown: sunLayer.liveShown
    readonly property real sunLiveImageLastCheckMs: sunLayer.lastCheckMs
    // Test inputs: the image's URL, the check offset within each window in ms (NaN = random) and the
    // request time limit in real ms (NaN = the default). The wallpaper leaves them at their defaults.
    property string sunImageUrl: SunImage.IMAGE_URL
    property real sunImageCheckOffsetMs: NaN
    property real sunImageRequestTimeoutMs: NaN

    // NOAA's aurora forecast (docs/aurora-data.md): with the Earth shown and this on, the OVATION grid
    // is fetched (one conditional GET per 30-minute window) and its picture held for the shader. Off
    // by default, so that a bare EarthView never contacts NOAA; the wallpaper passes its Auroras entry
    // (on by default; WallpaperView.qml). The grid, live or local, is held only while the Earth's maps
    // are requested with this on, and the globe draws the auroras from it (docs/renderer.md "Auroras").
    property bool auroras: false
    // Test inputs: the forecast's URL, a local grid picture in place of the forecast (a 4096 × 19
    // picture as aurora.mjs encodes it; its cap bound is read back from it, it has no Observation Time
    // and is never stale), the check offset within each window in ms (NaN = random) and the request
    // time limit in real ms (NaN = the default). The wallpaper leaves them at their defaults.
    property string auroraUrl: Aurora.OVATION_URL
    property url auroraGridImage: ""
    property real auroraCheckOffsetMs: NaN
    property real auroraRequestTimeoutMs: NaN
    // Read-only aurora state, changed only by the scheduler's updates: whether a grid is committed,
    // its cap bound (aurora.mjs capCos: the cosine of the angle from the nearer geomagnetic pole within
    // which cells of at least 4 % lie, −2 when there is none; NaN while no grid is committed), its
    // Observation Time (ms since the Unix epoch; NaN while none and for a local picture) and the
    // committed picture's URL ("" while none).
    readonly property bool auroraGridShown: auroraLayer.gridShown
    readonly property real auroraCapBound: auroraLayer.capBound
    readonly property real auroraObservationMs: auroraLayer.observationMs
    readonly property url auroraGridSource: auroraLayer.source

    // The ISS's orbit (docs/iss-data.md): with the Earth shown (the Earth & Moon view included) and
    // either of these on, the station's elements are fetched from CelesTrak (one GET per 12-hour
    // window) and held in issElements. iss is the station in the Earth's views: its marker and its label,
    // drawn while there are elements at most 14 days from the instant shown. issWanted is a view that
    // needs its orbit whatever iss says, by default the ISS views; alone it draws nothing. Both are off by
    // default outside those views, so that a bare EarthView never contacts CelesTrak; the wallpaper passes
    // its Iss entry (on by default) as iss and leaves issWanted at its default.
    property bool iss: false
    property bool issWanted: root.issView !== ""
    // Whether the station's path is drawn: with the marker while iss is on, and in the view issAbove
    // whatever iss says; never in issChase. The wallpaper passes its IssPath entry. A change of iss or
    // issPath takes effect with the next scheduler update, which it asks for.
    property bool issPath: true
    // The elements' URL (CelesTrak's by default; tests point it at a loopback server).
    property string issUrl: OrbitAgent.ORBIT_URL
    // Where the last answer's record outlives the process (IssStore.qml, or any object with load() and
    // save(text)); null, the default, for nowhere. It is read only while the orbit is wanted and written only
    // while the view is not paused; neither asks for an update or a frame.
    property var issStore: null
    // Test inputs: elements used instead of a request (sgp4.mjs parseCsv's fields; null for none), the
    // offset of the request within each window in ms (NaN = random) and the request time limit in real
    // ms (NaN = the default). The wallpaper leaves them at their defaults.
    property var issElementsOverride: null
    property real issCheckOffsetMs: NaN
    property real issRequestTimeoutMs: NaN
    // Read-only: the station's elements (sgp4.mjs parseCsv's fields), changed only by the scheduler's
    // updates; null while none are held, with another body shown and with iss and issWanted off. Not
    // filtered by their age: the orbit drawn from them is (iss.mjs orbitInAge).
    readonly property var issElements: orbitAgent.elements
    // Read-only: whether the ISS view drawn flies the live elements; false on the fallback orbit, while the
    // view waits for an orbit, and outside the ISS views. Changed only by the scheduler's updates.
    readonly property bool issLive: priv.issLive
    // Read-only: the station's next visible pass over the place lat, lon, { startMs, endMs, maxElevation }
    // (Unix ms, degrees; isspasses.mjs passWatch), null when none starts within 3 days. Changed only by the
    // scheduler's updates, and only while minuteTicks and iss are on, the Earth is drawn and the live elements
    // are young enough; null otherwise, never from the fallback orbit. A search runs inside an update that is
    // made anyway and asks for none (docs/pacing.md "Info line").
    readonly property var issPass: priv.issPassState !== null ? priv.issPassState.pass : null
    // How many searches for a pass have run (for tests).
    readonly property int issPassSearchCount: priv.issPassSearchCount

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
    // of the sub-solar point; with another body, "fromEarth" (as seen from the Earth) stands over
    // its sub-Earth point with the light-time, and acts as "fixed" with the Earth. The camera
    // latitude is the place's in every mode but "fromEarth".
    property string motion: Pacing.DEFAULT_MOTION
    // The effective motion as of the last scheduler update (fromEarth with the Earth gives fixed).
    readonly property string effectiveMotion: scheduler.shownMotion
    // The band animation of Jupiter and Saturn (shaders/body.frag's band flow, its phase from the
    // scheduler's instant; pacing.mjs bandIntervalMs paces it by the one-pixel rule). Off by default;
    // without effect for every other body. Takes effect with the next scheduler update.
    property bool bandAnimation: false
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
    // A change shows with the next scheduler update, which it asks for.
    property string cloudMode: Clouds.DEFAULT_CLOUD_MODE
    // Whether a view above zoom 1 shows the finest live map (clouds.mjs liveResolution); off, the map wanted is the
    // smaller one at every zoom. A change is latched by the next scheduler update, which it asks for; the clouds shown
    // stay until the picture of the other size is ready.
    property bool fineClouds: true
    // Read-only live-cloud state: whether the clouds on screen are a live map, and the scheduler time (ms since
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
    // Test input: the Moon map of the night sky (docs/renderer.md "The Moon and the planets"), its
    // northern and southern halves side by side. The wallpaper leaves it at its default.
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

    // The Earth: true once all three textures are loaded (of the relief pictures the one wanted; a change between the two
    // never makes it false) and the clouds have been complete once since
    // the start, or since the last return to the Earth from another body (CloudLayer.readyOnce,
    // latched, so a cloud mode change while the Earth is shown never hides the globe). Another body: true
    // once its map (and Saturn's ring strip) is loaded. The Sun: true unless the local picture of its
    // disc (sunImage) is still being read or loaded; the live image is never waited for. False while a
    // body change is pending.
    readonly property bool texturesReady: priv.mapsBody === priv.body && (priv.body === "earth"
        ? dayImage.status === Image.Ready && nightImage.status === Image.Ready
            && reliefMap.ready && cloudLayer.readyOnce
        : priv.body === "sun" ? !sunLayer.localPending
        : bodyImage.status === Image.Ready && (root.bodyLook === null || root.bodyLook.ring === null || ringImage.status === Image.Ready))
    // The globe is shown by the update that follows (priv.bodyShown). The request is the one the last map's
    // Image.Ready makes, in the same turn of the event loop; with maps from Qt's pixmap cache, as in a second
    // view, that one can be served before this property has changed. The update that commits the clouds, the last
    // map as a rule, shows the globe itself.
    onTexturesReadyChanged: {
        if (!root.texturesReady)
            priv.bodyShown = false;
        else if (!priv.committingClouds)
            scheduler.boost(0);
    }
    // True once the textures are loaded and the globe (the Earth, the body or the Sun) is shown.
    readonly property bool ready: root.texturesReady
        && (priv.body === "earth" ? earthEffect.visible : priv.body === "sun" ? sunEffect.visible : bodyEffect.visible)

    // The look of the body drawn (bodylook.mjs; null for the Earth) and its state at the scheduler's
    // instant for the motion shown (bodylook.mjs bodyStateForMotion: with the light-time in
    // "fromEarth"; null for the Earth).
    readonly property var bodyLook: BodyLook.bodyLook(priv.body)
    readonly property var bodyState: root.bodyLook !== null && isFinite(scheduler.timeMs)
        ? BodyLook.bodyStateForMotion(priv.body, scheduler.shownMotion, scheduler.timeMs) : null

    // The unit direction to the Sun in the frame of the body drawn (Earth-fixed for the Earth). With the
    // Sun drawn it is the Earth's sub-solar direction, which nothing of the Sun uses (the night sky
    // takes the always-day exposure then).
    readonly property var sunDirection: {
        if (!isFinite(scheduler.timeMs))
            return Astronomy.latLonToVec(0, 0);
        const subsolar = root.bodyState !== null ? root.bodyState.sun : Astronomy.subsolarOfDate(scheduler.timeMs);
        return Astronomy.latLonToVec(subsolar.lat, subsolar.lon);
    }
    // The shadow's geometry for the scheduler's instant (null with the eclipse input off as of
    // the last scheduler update, or with another body) and the shader's eclipse uniforms from it.
    readonly property var shadowGeometry: priv.solarEclipseActive && priv.body === "earth" && isFinite(scheduler.timeMs)
        ? Shadow.shadowGeometry(scheduler.timeMs) : null
    readonly property var eclipseUniforms: Shadow.eclipseUniforms(root.shadowGeometry)
    // The shader's aurora uniforms (aurora.mjs auroraUniforms) for the auroras input and the body as
    // of the last scheduler update, the committed grid (changed only by the layer's commit() in an
    // update) and the scheduler's instant: every input changes only within a scheduler update.
    readonly property var auroraUniforms: Aurora.auroraUniforms({
            auroras: priv.aurorasActive,
            body: priv.body,
            gridShown: auroraLayer.gridShown,
            capBound: auroraLayer.capBound,
            observationMs: auroraLayer.observationMs,
            forecastMs: auroraLayer.forecastMs,
            timeMs: scheduler.timeMs
        })
    // The Earth's shadow at the Moon for the scheduler's instant (shadow.mjs lunarShadowGeometry):
    // null with the lunar-eclipse input off as of the last scheduler update, before the first
    // update, or while no Moon is drawn (with the Earth: the night sky off and not the Earth & Moon
    // view; with another body: a body other than the Moon).
    readonly property var lunarShadow: priv.lunarEclipseActive
        && (priv.body === "earth" ? priv.nightSkyActive || priv.earthMoonActive : priv.body === "moon")
        && isFinite(scheduler.timeMs) ? Shadow.lunarShadowGeometry(scheduler.timeMs) : null
    // The screen rectangle of the globe item: the atmosphere shell of the Earth, the bounding sphere of
    // another body (bodylook.mjs boundRadius: Saturn with its rings) or of the Sun's corona (3.2).
    readonly property var globeRect: root.cameraParams
        ? Camera.globeScreenRect(root.cameraParams, root.width, root.height, BodyLook.boundRadius(priv.body))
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
        zoom: root.zoom * BodyLook.fit(root.body)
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
        issView: root.issView
        // The orbit the ISS view flies, chosen in onAboutToUpdate.
        issViewOrbit: priv.issViewOrbit
        body: root.body
        bandAnimation: root.bandAnimation
        // The granulation's term while the procedural disc is drawn (latched with the picture of the
        // disc in each update, before the interval is computed).
        sunGranulation: priv.sunImageDiscShown === null
        // The ISS's marker drawn by this update (set in it, before the interval is computed).
        issOrbit: priv.shownIssView === "" ? priv.issShownOrbit : null
        issPixelScale: Screen.devicePixelRatio

        // Before the update reads its inputs: the body first, because the station's elements are wanted
        // only with the Earth latched, then the elements (new ones are committed, those no longer wanted
        // released, only here), then the orbits they give.
        onAboutToUpdate: timeMs => {
            root.latchBody();
            orbitAgent.commit();
            root.chooseOrbits(timeMs);
        }

        // One frame per update. The night sky, the constellations, the eclipses, the auroras, the
        // Earth & Moon view's Moon, the ISS and its views follow the nightSky, skyLabels, solarEclipse,
        // lunarEclipse, auroras, view, iss and issPath inputs only here, so a change while paused draws
        // nothing until the next update.
        onFrameRequested: {
            // The ISS view and the live map wanted, which follows fineClouds and the camera the view is at or flies to,
            // so that a change of the view asks only for the map it ends on.
            priv.shownIssView = scheduler.shownIssView;
            priv.cloudResolution = Clouds.liveResolution({ zoom: scheduler.targetCamera.zoom, fine: root.fineClouds });
            // The clouds before everything that asks whether the globe is shown: a new map ready is committed, one of a
            // mode left is released, only here.
            priv.committingClouds = true;
            cloudLayer.commit();
            priv.committingClouds = false;
            priv.drawnBody = priv.body;
            priv.solarEclipseActive = root.solarEclipse;
            priv.lunarEclipseActive = root.lunarEclipse;
            priv.aurorasActive = root.auroras;
            priv.nightSkyActive = root.nightSky;
            priv.skyLabelsActive = root.skyLabels;
            priv.earthMoonActive = scheduler.earthMoonActive;
            priv.issPathActive = root.issPath;
            priv.issShownOrbit = priv.body !== "earth" || !root.texturesReady || priv.shownIssView === "issChase" ? null
                : priv.shownIssView !== "" ? priv.issViewOrbit : root.iss ? priv.issLiveOrbit : null;
            priv.bandAnimationActive = root.bandAnimation;
            root.updateIssPass(scheduler.timeMs);
            root.updateViewMoon();
            root.updateDetail();
            // The station's model with the first update of an ISS view, but never beside detail tiles just released.
            priv.issModelActive = priv.shownIssView !== "" && !detailLayer.releasing;
            earthEffect.update();
            if (issLayerLoader.item) {
                const station = issLayerLoader.item as IssLayer;
                station.update();
                priv.issTakenBoxes = station.takenBoxes;
            } else {
                priv.issTakenBoxes = [];
            }
            if (issModelLoader.item)
                (issModelLoader.item as IssModel).update();
            if (nightSkyLoader.item)
                (nightSkyLoader.item as NightSky).update();
            viewMoon.update();
            // The Sun's picture: a new one ready is shown, a released one dropped, only here.
            sunLayer.commit();
            // The aurora grid's picture: a new one ready is committed, a released one dropped, only here.
            auroraLayer.commit();
            priv.bodyShown = root.texturesReady;
            priv.sunImageDiscShown = priv.body === "sun" && priv.mapsBody === "sun" ? root.sunImageDiscUsable() : null;
            if (priv.body === "sun")
                sunEffect.update();
            else
                bodyEffect.update();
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
        // The bandAnimation input as of the last scheduler update: the band flow's uniforms follow it.
        property bool bandAnimationActive: false
        // The lunarEclipse input as of the last scheduler update: whether the Earth's shadow at the
        // Moon is computed.
        property bool lunarEclipseActive: false
        // The auroras input as of the last scheduler update: whether the globe draws the auroras.
        property bool aurorasActive: false
        // The ISS view drawn as of the last scheduler update ("" for none), the live cloud map wanted (clouds.mjs
        // liveResolution; "" before the first update), and whether the station's model exists.
        property string shownIssView: ""
        property string cloudResolution: ""
        // An update is committing the clouds, and shows the globe if that makes it ready.
        property bool committingClouds: false
        property bool issModelActive: false
        // The elements last committed with their orbit (null for elements that give none), built once per
        // set, so that everything drawn from them shares one object.
        property var orbitElements: null
        property var elementsOrbit: null
        // As of the last scheduler update: the live orbit (null without elements young enough), the orbit
        // the ISS view chosen flies (null while it waits for one, and outside the ISS views) and whether that
        // is the live one.
        property var issLiveOrbit: null
        property var issViewOrbit: null
        property bool issLive: false
        // The ISS view chosen waits for an orbit; and its wait is over (issWaitTimer), until the ISS views
        // are left.
        property bool issWaiting: false
        property bool issWaitOver: false
        // The orbit of the ISS layer as of the last scheduler update (sgp4.mjs initOrbit(); null while
        // the station is off, another body is drawn, the globe is not ready, there are no elements young
        // enough or the view is issChase; in issAbove the orbit the view flies): the IssLayer item exists
        // only with one. And the issPath input as of that update.
        property var issShownOrbit: null
        property bool issPathActive: true
        // The search for the station's next visible pass as of the last scheduler update (isspasses.mjs
        // passWatch; null while it is not wanted or there is no live orbit), and the searches made.
        property var issPassState: null
        property int issPassSearchCount: 0
        // The boxes of the station's marker and label as of the last scheduler update (IssLayer
        // takenBoxes; empty without them), which the night sky's texts keep clear of.
        property var issTakenBoxes: []
        // Whether the last scheduler update showed the Earth & Moon view: the view's Moon map is
        // loaded and its Moon drawn only then.
        property bool earthMoonActive: false
        // The view's Moon as of the last scheduler update (skybodies.mjs skyMoon for the view's
        // camera; null outside the view) and whether it is drawn (in frame with its map loaded).
        property var viewMoon: null
        property bool viewMoonShown: false
        // The Moon map's failure has been logged (once per map).
        property bool viewMoonErrorLogged: false

        // The body drawn, as of the last scheduler update (the scheduler's effectiveBody), and the
        // body whose maps are requested: the same, or "" in the frame without a globe of a body
        // change. Both start bound to the body given at creation, whose maps load at once; the
        // bindings are released when the view is complete.
        property string body: scheduler.effectiveBody
        property string mapsBody: scheduler.effectiveBody
        // The body the camera shown was made for: the body drawn as of the last scheduler update that wrote
        // a camera. It differs from body only while an ISS view waits for its orbit after a body change; the
        // Earth is hidden then.
        property string drawnBody: ""
        property bool completed: false
        // A body change is pending (phase 1 done: every map source cleared) and how far the frame
        // without a globe has got: 0 = requested, 1 = its synchronisation started
        // (afterAnimating), 2 = synchronised (afterSynchronizing); the swap after 2 ends it.
        property bool switchPending: false
        property int switchStage: 0
        // The body map's failure has been logged (once per map).
        property bool bodyMapErrorLogged: false
        // Whether the last scheduler update found the maps of the body drawn (the Earth's too) loaded, and
        // they still are: the globe is shown only from an update, so a map reaching Image.Ready draws with
        // that update's frame, and one that arrives while paused shows with the resume's.
        property bool bodyShown: false
        // The disc in the picture of the Sun (sunimage.mjs discOfRow) as of the last scheduler update
        // that drew the disc from it (a picture with a plausible disc shown); null draws the procedural
        // disc with the granulation.
        property var sunImageDiscShown: null
    }

    Component.onCompleted: {
        // Keep the body of the creation and release the bindings.
        priv.body = scheduler.effectiveBody;
        priv.mapsBody = priv.body;
        priv.completed = true;
        // A view created paused makes no update, but loads its maps.
        root.requestRelief();
    }

    // The orbits of the scheduler update at the instant timeMs, from the elements just committed: the live
    // one, and the one the ISS view chosen flies (iss.mjs viewOrbit). The view waits for a live orbit
    // unless the request failed, the elements held cannot be flown, or the wait is over.
    function chooseOrbits(timeMs) {
        const elements = root.issElements, issView = scheduler.issView;
        if (!Iss.sameElements(elements, priv.orbitElements)) {
            priv.orbitElements = elements;
            priv.elementsOrbit = Iss.orbitOf(elements);
        }
        priv.issLiveOrbit = priv.elementsOrbit !== null && Iss.orbitInAge(priv.elementsOrbit, timeMs) ? priv.elementsOrbit : null;
        if (issView === "")
            priv.issWaitOver = false;
        const flown = issView === "" ? null
            : Iss.viewOrbit(priv.issLiveOrbit, elements !== null || orbitAgent.failed || priv.issWaitOver, timeMs);
        priv.issViewOrbit = flown !== null ? flown.orbit : null;
        priv.issLive = flown !== null && flown.live;
        priv.issWaiting = issView !== "" && flown === null;
    }

    // The station's next visible pass at the instant timeMs, once per scheduler update that draws. The orbit is
    // the shared one of chooseOrbits, the same object while the elements are, because another object counts as
    // new elements.
    function updateIssPass(timeMs) {
        const state = root.minuteTicks && root.iss && priv.body === "earth"
            ? IssPasses.passWatch(priv.issPassState, { orbit: priv.issLiveOrbit, lat: root.lat, lon: root.lon, timeMs: timeMs }) : null;
        if (state === priv.issPassState)
            return;
        priv.issPassState = state;
        if (state !== null)
            priv.issPassSearchCount += 1;
    }

    // How long an ISS view waits for a live orbit in real time, before it flies the fallback orbit. It runs
    // only while the view waits and is not paused, and starts from the beginning after a pause.
    Timer {
        id: issWaitTimer
        objectName: "issWaitTimer"

        interval: 2000
        running: priv.issWaiting && !scheduler.paused
        onTriggered: {
            priv.issWaitOver = true;
            scheduler.boost(0);
        }
    }

    // Called on each scheduler update, first: a body different from the one drawn starts a body
    // change (phase 1): the new body is drawn from now on, every map source is cleared (both globe
    // items hide) and the clouds' readiness latch is held, and a frame of the window is requested, so that the frame without a globe is
    // drawn also when nothing visible changed. A further change while one is pending only changes
    // the body drawn. Phase 2 (finishBodySwitch) follows the frame.
    function latchBody() {
        if (!priv.completed || scheduler.effectiveBody === priv.body)
            return;
        priv.body = scheduler.effectiveBody;
        // An ISS view that waits for its orbit ends this update before the live map wanted is latched
        // (onFrameRequested); the one of the body before must not be asked for meanwhile. The view's camera is not known
        // yet, but it is close in every orbit.
        if (scheduler.issView !== "")
            priv.cloudResolution = Clouds.liveResolution({ zoom: Infinity, fine: root.fineClouds });
        if (priv.switchPending)
            return;
        cloudLayer.holdReady();
        priv.mapsBody = "";
        reliefMap.clear();
        priv.switchStage = 0;
        priv.switchPending = true;
        if (root.Window.window)
            root.Window.window.update();
    }

    // Phase 2 of a body change: the frame without a globe has been synchronised and swapped, so the
    // old maps are no longer held by the scene graph; the maps of the body drawn are requested.
    function finishBodySwitch() {
        priv.switchPending = false;
        priv.switchStage = 0;
        priv.mapsBody = priv.body;
        // Back to the Earth: the cloud mode has been applied by the assignment above, so the clouds'
        // latch starts again from the cloud map now requested, and the Earth waits for it as at
        // start-up.
        if (priv.body === "earth") {
            cloudLayer.releaseReady();
            root.requestRelief();
        }
        // The Sun has no map whose Image.Ready would ask for the update that shows it: one update now
        // (with a local picture of its disc set, the picture shown asks instead).
        if (priv.body === "sun" && !sunLayer.localPending)
            scheduler.boost(0);
    }

    // The disc of the picture of the Sun to draw (sunImageDisc): only while the layer shows a picture
    // with a plausible disc; null otherwise.
    function sunImageDiscUsable(): var {
        return sunLayer.imageShown ? sunLayer.disc : null;
    }

    // Phase 2's trigger, connected only while a body change is pending. afterAnimating is emitted on
    // the GUI thread right before it hands the frame to the render thread for synchronisation and
    // waits for it, so the synchronisation that follows sees phase 1; afterSynchronizing and
    // frameSwapped are emitted on the render thread and queued to the GUI thread in their order. A
    // synchronisation or a swap already in flight when phase 1 ran belongs to an earlier frame: it
    // may be delivered after phase 1, but before this frame's afterAnimating, so it is not taken.
    Connections {
        target: priv.switchPending ? root.Window.window : null
        function onAfterAnimating() {
            if (priv.switchStage === 0)
                priv.switchStage = 1;
        }
        function onAfterSynchronizing() {
            if (priv.switchStage === 1)
                priv.switchStage = 2;
        }
        function onFrameSwapped() {
            if (priv.switchStage === 2)
                root.finishBodySwitch();
        }
    }

    // The detail window and the relief picture for the camera the view is at or flies to, once per scheduler update:
    // tiles wanted no more are released, a window that has moved is replaced and one that is loaded is shown, only
    // here, and so is the picture that the globe is drawn with. The camera a flight ends at decides, so a flight
    // loads only the window it ends on.
    function updateDetail() {
        detailLayer.commit(root.tilesWanted() ? scheduler.targetCamera : null, root.pixelWidth, root.pixelHeight, root.detailTileBase.toString());
        root.requestRelief();
        reliefMap.commit();
    }

    // Whether the view is to show detail tiles, from the inputs of this moment: the first maps are requested before
    // any update has latched them. Without a readable small relief picture there are none, because the fine one and
    // tiles together exceed the budget of graphics memory.
    function tilesWanted(): bool {
        const safe = scheduler.inputs();
        return Detail.windowWanted({
            tiles: root.detailTiles,
            base: root.detailTileBase.toString(),
            body: priv.body,
            mapsBody: priv.mapsBody,
            earthMoon: scheduler.earthMoon,
            issView: scheduler.issView,
            zoom: safe.zoom,
            motion: scheduler.effectiveMotion,
            orbitSpeed: safe.orbitSpeed
        }) && !reliefMap.isUnreadable(root.coarseReliefMap);
    }

    // Requests the relief picture wanted: the small one while tiles are wanted and can be used, else the fine one,
    // which has to wait until the tiles have given their textures up. A fine picture that is drawn stays until the
    // tiles' folder has been found complete, so that a folder that cannot be used costs nothing.
    function requestRelief() {
        if (priv.mapsBody !== "earth")
            return;
        const coarse = root.tilesWanted() && !detailLayer.failed && (detailLayer.folderFound || !reliefMap.fineDrawn);
        reliefMap.want(coarse, detailLayer.shownWindow.w === 0 && !detailLayer.releasing, root.normalSpecularMap, root.coarseReliefMap);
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
    onFineCloudsChanged: scheduler.boost(0)
    onSkyLabelsChanged: scheduler.boost(0)
    onIssChanged: scheduler.boost(0)
    onIssPathChanged: scheduler.boost(0)
    onNormalSpecularMapChanged: root.reliefInputChanged()
    onCoarseReliefMapChanged: root.reliefInputChanged()
    onDetailTilesChanged: root.detailInputChanged()
    onDetailTileBaseChanged: root.detailInputChanged()
    onHeightChanged: scheduler.boost(0)

    function detailInputChanged() {
        detailLayer.inputChanged();
        reliefMap.retry();
        scheduler.boost(0);
    }

    // Another URL for a relief picture: both are released, and the globe waits for the one wanted.
    function reliefInputChanged() {
        if (!priv.completed)
            return;
        reliefMap.clear();
        root.requestRelief();
        scheduler.boost(0);
    }

    // The URL of a file under bodyMapBase.
    function bodyMapUrl(file: string): url {
        return root.bodyMapBase.toString() + file;
    }

    function vector3(v) {
        return Qt.vector3d(v.x, v.y, v.z);
    }

    Rectangle {
        anchors.fill: parent
        color: "black"
    }

    // Whether a map's file is a packed pyramid.
    function isPyramid(map: url): bool {
        return map.toString().endsWith(".ktx");
    }

    // The size in texels of a map, for a pyramid that of its level 0 (two thirds of the file's
    // height).
    function mapTexSize(map: Image): vector2d {
        return Qt.vector2d(Math.max(map.sourceSize.width, 1), Math.max(map.sourceSize.height * (root.isPyramid(map.source) ? 2 / 3 : 1), 1));
    }

    // The last level of a pyramid, the one 16 to 31 texels wide, or -1 for an ordinary picture.
    function mapLastLevel(map: Image): real {
        return root.isPyramid(map.source) ? Math.floor(Math.log2(Math.max(map.sourceSize.width, 1))) - 4 : -1;
    }

    // The texture sources (invisible): day map, night map, and, in ReliefMap, the map with the relief's x and y
    // in red and green and the water in alpha, requested only while the Earth's maps are (priv.mapsBody).
    // Each loads asynchronously; reaching Image.Ready requests one redraw through the scheduler. A pyramid carries its smaller levels itself and has no mip chain of
    // Qt's: a mipmapping sampler would find its texture incomplete. Without a source the flag is already the
    // coming map's, because changing it on a loading Image starts the load again.
    Image {
        id: dayImage
        objectName: "dayMapImage"
        visible: false
        source: priv.mapsBody === "earth" ? root.dayMap : ""
        mipmap: !root.isPyramid(dayImage.source.toString() !== "" ? dayImage.source : root.dayMap)
        smooth: true
        asynchronous: true
        onStatusChanged: if (status === Image.Ready) scheduler.boost(0)
    }

    Image {
        id: nightImage
        objectName: "nightMapImage"
        visible: false
        source: priv.mapsBody === "earth" ? root.nightMap : ""
        mipmap: !root.isPyramid(nightImage.source.toString() !== "" ? nightImage.source : root.nightMap)
        smooth: true
        asynchronous: true
        onStatusChanged: if (status === Image.Ready) scheduler.boost(0)
    }

    // The relief and water map in its two sizes, one of which is held: the fine one, or the small one beside detail
    // tiles (requestRelief()). What is drawn changes only in an update (updateDetail).
    ReliefMap {
        id: reliefMap

        onUpdateWanted: scheduler.boost(0)
    }

    // The body's map and Saturn's ring strip, requested only while that body's maps are
    // (priv.mapsBody). Each loads asynchronously; reaching Image.Ready requests one redraw through
    // the scheduler; a failure logs one warning and the body is not shown. The strip has no mipmaps
    // (one tap at level 0, docs/renderer.md "Other bodies").
    Image {
        id: bodyImage
        objectName: "bodyMapImage"
        visible: false
        readonly property var look: BodyLook.bodyLook(priv.mapsBody)
        source: bodyImage.look !== null ? root.bodyMapUrl(bodyImage.look.map) : ""
        mipmap: true
        smooth: true
        asynchronous: true
        onSourceChanged: priv.bodyMapErrorLogged = false
        onStatusChanged: {
            if (bodyImage.status === Image.Ready) {
                scheduler.boost(0);
            } else if (bodyImage.status === Image.Error && !priv.bodyMapErrorLogged) {
                priv.bodyMapErrorLogged = true;
                console.warn("EarthView: the body map failed to load: " + bodyImage.source);
            }
        }
    }

    Image {
        id: ringImage
        objectName: "ringMapImage"
        visible: false
        readonly property var look: BodyLook.bodyLook(priv.mapsBody)
        source: ringImage.look !== null && ringImage.look.ring !== null ? root.bodyMapUrl(ringImage.look.ring.map) : ""
        mipmap: false
        smooth: true
        asynchronous: true
        onStatusChanged: {
            if (ringImage.status === Image.Ready)
                scheduler.boost(0);
            else if (ringImage.status === Image.Error)
                console.warn("EarthView: the ring map failed to load: " + ringImage.source);
        }
    }

    // The cloud map and the view's live-cloud agent while the Earth's maps are requested (priv.mapsBody); a body
    // change makes `wanted` false in the update that starts it, which releases every map in that update. A map
    // ready to be shown asks for one update, which commits it (onFrameRequested).
    CloudLayer {
        id: cloudLayer
        objectName: "cloudLayer"

        redrawScheduler: scheduler
        wanted: priv.mapsBody === "earth"
        mode: root.cloudMode
        bundledMap: root.bundledCloudMap
        baseUrl: root.liveCloudsBaseUrl
        resolution: priv.cloudResolution
        checkOffsetMs: root.liveCloudCheckOffsetMs
        requestTimeoutMs: root.liveCloudRequestTimeoutMs

        onShownChanged: scheduler.boost(0)
    }

    // The detail window's tiles, committed by each scheduler update (updateDetail). A window loaded, and tiles that
    // cannot be used while the fine relief picture is not held, ask for one update.
    DetailTiles {
        id: detailLayer
        objectName: "detailTiles"

        room: !reliefMap.fineHeld

        onShownChanged: scheduler.boost(0)
        // The folder is complete: the small relief picture loads now, and an update draws it.
        onFolderFoundChanged: if (detailLayer.folderFound && !detailLayer.room) root.requestRelief()
        // Two things wait for the textures of released tiles and come with an update: the fine relief picture's
        // request and the station's model (onFrameRequested).
        onReleasingChanged: {
            if (!detailLayer.releasing && (reliefMap.waiting || priv.shownIssView !== "" && !priv.issModelActive))
                scheduler.boost(0);
        }
    }

    ShaderEffect {
        id: earthEffect
        objectName: "earthEffect"

        x: root.globeRect.x
        y: root.globeRect.y
        width: root.globeRect.width
        height: root.globeRect.height
        visible: root.globeRect.width > 0 && root.globeRect.height > 0 && root.texturesReady && priv.bodyShown && priv.body === "earth"
            && priv.drawnBody === "earth"
        blending: false
        fragmentShader: Qt.resolvedUrl("../shaders/earth.frag.qsb")

        property Image dayMap: dayImage
        property vector2d dayTexSize: root.mapTexSize(dayImage)
        property real dayLast: root.mapLastLevel(dayImage)
        property Image nightMap: nightImage
        property vector2d nightTexSize: root.mapTexSize(nightImage)
        property real nightLast: root.mapLastLevel(nightImage)
        property Image normalSpecularMap: reliefMap.shown
        property vector2d normalTexSize: root.mapTexSize(reliefMap.shown)
        property real normalLast: root.mapLastLevel(reliefMap.shown)
        property vector3d camPos: root.vector3(root.frame.camPos)
        property vector3d camForward: root.vector3(root.frame.camForward)
        property vector3d camRight: root.vector3(root.frame.camRight)
        property vector3d camUp: root.vector3(root.frame.camUp)
        property vector4d planeMap: Qt.vector4d(root.frame.planeMap.x, root.frame.planeMap.y, root.frame.planeMap.z, root.frame.planeMap.w)
        property real planePerPixel: root.frame.planePerPixel
        property vector3d sunDir: root.vector3(root.frame.sunDir)
        property Image cloudMap: cloudLayer.front
        // The size of the whole cloud map, and where the texture holds its rows (shaders/earth.frag, cloudPack): a
        // packed map, told by the size of the decoded picture, holds the rows within 67.5° in three bands (cloudpack.mjs
        // pictureBands()), any other all rows.
        readonly property size cloudPicture: Qt.size(Math.max(cloudLayer.front.implicitWidth, 1),
            Math.max(cloudLayer.front.implicitHeight, 1))
        readonly property var cloudBands: CloudPack.pictureBands(cloudPicture.width, cloudPicture.height)
        property vector2d cloudTexSize: Qt.vector2d(cloudPicture.width, cloudBands !== null ? cloudPicture.width / 2 : cloudPicture.height)
        property vector4d cloudPack: cloudBands !== null ? Qt.vector4d(cloudBands.first, cloudBands.rows, cloudBands.step, 1)
            : Qt.vector4d(0, cloudPicture.height, cloudPicture.height, 0)
        property real cloudsOn: cloudLayer.cloudsOn ? 1 : 0
        property vector3d moonPos: root.vector3(root.eclipseUniforms.moonPos)
        property vector3d sunPos: root.vector3(root.eclipseUniforms.sunPos)
        property real sunRadius: root.eclipseUniforms.sunRadius
        property real eclipseOn: root.eclipseUniforms.eclipseOn
        property real eclipseCos: root.eclipseUniforms.eclipseCos
        // The auroras: the committed grid picture (only the aurora layer's own Images, never a map of
        // another sampler; without a grid a never-loaded Image, for which Qt binds its dummy texture)
        // and its uniforms.
        property Image auroraMap: auroraLayer.front
        property real auroraOn: root.auroraUniforms.auroraOn
        property vector3d poleN: root.vector3(root.auroraUniforms.poleN)
        property vector3d poleS: root.vector3(root.auroraUniforms.poleS)
        property real auroraCapCos: root.auroraUniforms.auroraCapCos
        property real auroraTime: root.auroraUniforms.auroraTime
        // The detail window: its place, its tiles' size and one sampler per tile (never an Image of another
        // sampler; without a tile a never-loaded one, for which Qt binds its dummy texture).
        property vector4d detailWindow: detailLayer.shownWindow
        property vector4d detailTile: detailLayer.tileTexels
        property Image dayTile0: detailLayer.dayTile0
        property Image dayTile1: detailLayer.dayTile1
        property Image dayTile2: detailLayer.dayTile2
        property Image dayTile3: detailLayer.dayTile3
        property Image nightTile0: detailLayer.nightTile0
        property Image nightTile1: detailLayer.nightTile1
        property Image nightTile2: detailLayer.nightTile2
        property Image nightTile3: detailLayer.nightTile3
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
            // The night sky's Moon and planets only with the Earth.
            bodiesOn: priv.body === "earth"
            // With the Sun the sky is always "day" (upstream's cd = 1).
            alwaysDay: priv.body === "sun"
            takenBoxes: priv.issTakenBoxes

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

    // The ring sampler's Image of the Earth & Moon view's Moon: never given a source, so Qt binds its
    // dummy texture there (docs/renderer.md "Other bodies").
    Image {
        id: viewMoonRingImage
        objectName: "viewMoonRingImage"
        visible: false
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
        // The Moon map holds its northern and southern halves side by side (docs/renderer.md "Textures").
        property vector2d mapTexSize: Qt.vector2d(Math.max(viewMoonImage.sourceSize.width / 2, 1), Math.max(viewMoonImage.sourceSize.height * 2, 1))
        property real mapHalves: 1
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
        // No halo and no rings (shaders/body.frag skips both): the ring Image holds no map and Qt binds
        // its dummy texture. Never the Moon map: OpenGL keeps a texture's filtering with the texture,
        // so a second sampler on the map would set the map's filtering too, and the scene graph can
        // keep that sampler's earlier filtering (docs/renderer.md "Other bodies").
        property vector3d haloColor: Qt.vector3d(0, 0, 0)
        property real haloAmt: 0
        property real ringInner: 0
        property real ringOuter: 0
        property Image ringMap: viewMoonRingImage
        // No band flow (shaders/body.frag reads the map with one tap).
        property real flowAmt: 0
        property real flowTime: 0
        property vector3d vortex: Qt.vector3d(0, 0, 1)
    }

    // The station's path, marker and label (IssLayer.qml), loaded synchronously while there is an orbit
    // to show, so the update that finds one draws them. Declared after the night sky and the view's Moon,
    // so it draws on top.
    Loader {
        id: issLayerLoader
        objectName: "issLayerLoader"

        anchors.fill: parent
        active: priv.issShownOrbit !== null
        sourceComponent: IssLayer {
            objectName: "issLayer"

            orbit: priv.issShownOrbit
            timeMs: scheduler.timeMs
            cameraParams: root.cameraParams
            devicePixelRatio: Screen.devicePixelRatio
            pathOn: priv.issPathActive
            markerOn: priv.shownIssView === ""
        }
    }

    // The station itself in the ISS views (IssModel.qml), loaded synchronously by a scheduler update and
    // drawn on top of everything else of the Earth. Shown with the globe. Its table reaching Image.Ready
    // asks for one update.
    Loader {
        id: issModelLoader
        objectName: "issModelLoader"

        anchors.fill: parent
        active: priv.issModelActive
        visible: root.texturesReady && priv.bodyShown
        sourceComponent: IssModel {
            orbit: priv.issViewOrbit
            timeMs: scheduler.timeMs
            view: priv.shownIssView
            devicePixelRatio: Screen.devicePixelRatio

            onLoaded: scheduler.boost(0)
        }
    }

    // The Moon's lunar-eclipse uniforms when the Moon is the body drawn (skybodies.mjs
    // moonEclipseUniforms in the Moon's frame, from the Earth's shadow of shadow.mjs); null otherwise.
    readonly property var bodyEclipse: priv.body === "moon" && isFinite(scheduler.timeMs)
        ? SkyBodies.moonEclipseUniforms(root.lunarShadow, SkyBodies.moonToEarthFixed(scheduler.timeMs)) : null

    // The body drawn instead of the Earth (shaders/body.frag): upstream's body light with the body's
    // look (its night side raised "as seen from the Earth" near inferior conjunction, as upstream's
    // frame() does), the limb haze and the halo, Saturn's rings with both shadows, and for the Moon
    // the Earth's shadow during a lunar eclipse, in one pass over the body's bounding box (globeRect). Declared
    // after the night sky, so its disc and its rings cover the stars and the Milky Way; the halo adds
    // light; transparent elsewhere. Shown from the first scheduler update that finds the maps of the
    // body drawn loaded; drawn only from the scheduler's updates.
    ShaderEffect {
        id: bodyEffect
        objectName: "bodyEffect"

        readonly property var look: root.bodyLook
        readonly property bool rings: bodyEffect.look !== null && bodyEffect.look.ring !== null

        x: root.globeRect.x
        y: root.globeRect.y
        width: root.globeRect.width
        height: root.globeRect.height
        visible: priv.bodyShown && bodyEffect.look !== null && root.globeRect.width > 0 && root.globeRect.height > 0 && root.texturesReady
        blending: true
        fragmentShader: Qt.resolvedUrl("../shaders/body.frag.qsb")

        property vector3d camPos: root.vector3(root.frame.camPos)
        property vector3d camForward: root.vector3(root.frame.camForward)
        property vector3d camRight: root.vector3(root.frame.camRight)
        property vector3d camUp: root.vector3(root.frame.camUp)
        property vector4d planeMap: Qt.vector4d(root.frame.planeMap.x, root.frame.planeMap.y, root.frame.planeMap.z, root.frame.planeMap.w)
        property real planePerPixel: root.frame.planePerPixel
        property vector3d sunDir: root.vector3(root.frame.sunDir)
        property vector2d mapTexSize: Qt.vector2d(Math.max(bodyImage.sourceSize.width, 1), Math.max(bodyImage.sourceSize.height, 1))
        property real mapHalves: 0
        // The night-side ambient (bodylook.mjs nightAmbient): the look's, raised "as seen from the
        // Earth" while the body stands almost exactly between the Earth and the Sun (less than 6 % of
        // its disc lit; Venus and Mercury near inferior conjunction, never the Moon), from the state
        // at the scheduler's instant and motion, so it changes only with the scheduler's updates.
        readonly property var nightAmbient: BodyLook.nightAmbient(priv.body, scheduler.shownMotion, root.bodyState)
        property vector3d ambient: bodyEffect.nightAmbient ? Qt.vector3d(bodyEffect.nightAmbient[0], bodyEffect.nightAmbient[1],
            bodyEffect.nightAmbient[2]) : Qt.vector3d(0, 0, 0)
        property real rough: bodyEffect.look ? bodyEffect.look.rough : 1
        property vector3d haloColor: bodyEffect.look && bodyEffect.look.halo ? Qt.vector3d(bodyEffect.look.halo[0], bodyEffect.look.halo[1],
            bodyEffect.look.halo[2]) : Qt.vector3d(0, 0, 0)
        property real haloAmt: bodyEffect.look ? bodyEffect.look.haloAmt : 0
        property real ringInner: bodyEffect.rings ? bodyEffect.look.ring.inner : 0
        property real ringOuter: bodyEffect.rings ? bodyEffect.look.ring.outer : 0
        // No Earth in front of the body.
        property vector3d earthPos: Qt.vector3d(0, 0, 0)
        property real earthRadius: 0
        property real lunarEclipseOn: root.bodyEclipse ? root.bodyEclipse.lunarEclipseOn : 0
        property vector3d shadowPos: root.bodyEclipse ? root.vector3(root.bodyEclipse.shadowPos) : Qt.vector3d(0, 0, 0)
        property vector3d shadowSunDir: root.bodyEclipse ? root.vector3(root.bodyEclipse.shadowSunDir) : Qt.vector3d(0, 0, 1)
        property real shadowRadius: root.bodyEclipse ? root.bodyEclipse.shadowRadius : 0
        property real shadowSunRadius: root.bodyEclipse ? root.bodyEclipse.shadowSunRadius : 0
        property Image bodyMap: bodyImage
        // The ring strip for Saturn; for the other bodies the ring Image holds no map and Qt binds its
        // dummy texture. Never the body map: OpenGL keeps a texture's filtering with the texture, so
        // a second sampler on the body map would set the map's filtering too, and the scene graph can
        // keep that sampler's earlier filtering (docs/renderer.md "Other bodies").
        property Image ringMap: ringImage
        // The band flow of Jupiter and Saturn (bodylook.mjs flow) while the band animation is on as of
        // the last scheduler update: its amount and its phase at the scheduler's instant
        // (pacing.mjs bandPhase). Off, every flow uniform stays constant and the map is read once.
        readonly property bool flowing: priv.bandAnimationActive && bodyEffect.look !== null && bodyEffect.look.flow !== null
        property real flowAmt: bodyEffect.flowing ? bodyEffect.look.flow.amount : 0
        property real flowTime: bodyEffect.flowing && isFinite(scheduler.timeMs) ? Pacing.bandPhase(scheduler.timeMs) : 0
        property vector3d vortex: bodyEffect.look && bodyEffect.look.flow ? Qt.vector3d(bodyEffect.look.flow.vortex[0],
            bodyEffect.look.flow.vortex[1], bodyEffect.look.flow.vortex[2]) : Qt.vector3d(0, 0, 1)
    }

    // The picture of the Sun's disc and the view's live-image agent (SunImageLayer.qml): the live image
    // while the Sun's maps are requested (priv.mapsBody), the live image is on and no local picture is
    // set; the local picture (sunImage) while the Sun's maps are requested. Nothing is held otherwise,
    // so the images and their GPU textures exist only while the Sun is shown; a body change makes
    // `wanted` false in the update that starts it, which aborts a request in flight and releases the
    // picture in that update. A picture ready or to be released asks for one update, which commits it
    // (onFrameRequested), so the shader's picture changes only with the scheduler's updates.
    SunImageLayer {
        id: sunLayer
        objectName: "sunImageLayer"

        redrawScheduler: scheduler
        wanted: priv.mapsBody === "sun" && root.sunLiveImage && root.sunImage.toString() === ""
        intervalMin: root.sunCheckIntervalMin
        imageUrl: root.sunImageUrl
        checkOffsetMs: root.sunImageCheckOffsetMs
        requestTimeoutMs: root.sunImageRequestTimeoutMs
        localImage: priv.mapsBody === "sun" ? root.sunImage : ""

        onShownChanged: scheduler.boost(0)
    }

    // NOAA's aurora forecast and the view's agent (AuroraLayer.qml): the live grid while the Earth's
    // maps are requested (priv.mapsBody) with the auroras on and no local picture set; the local
    // picture (auroraGridImage) while the Earth's maps are requested with the auroras on. Nothing is
    // held otherwise; the frame without a globe of a body change makes `wanted` false in the update
    // that starts it, which aborts a request in flight and releases the picture in that update. The
    // Earth & Moon view keeps the Earth's maps, so the layer stays joined there. A picture ready or to
    // be released asks for one update, which commits it (onFrameRequested). Nothing samples it yet.
    AuroraLayer {
        id: auroraLayer
        objectName: "auroraLayer"

        redrawScheduler: scheduler
        wanted: priv.mapsBody === "earth" && root.auroras
        url: root.auroraUrl
        checkOffsetMs: root.auroraCheckOffsetMs
        requestTimeoutMs: root.auroraRequestTimeoutMs
        localImage: priv.mapsBody === "earth" && root.auroras ? root.auroraGridImage : ""

        onShownChanged: scheduler.boost(0)
    }

    // The ISS's orbit and the view's agent (IssOrbit.qml): it takes part in the requests while the body
    // drawn is the Earth, in every view of it. A body change makes `wanted` false in the update that
    // starts it, which aborts a request in flight and releases the elements in that update. Elements
    // that are new or to be released ask for one update, which commits them (onAboutToUpdate); so does, in
    // an ISS view, a request that failed, because the view then flies the fallback orbit.
    IssOrbit {
        id: orbitAgent
        objectName: "issOrbit"

        redrawScheduler: scheduler
        wanted: priv.body === "earth" && (root.iss || root.issWanted)
        url: root.issUrl
        elementsOverride: root.issElementsOverride
        checkOffsetMs: root.issCheckOffsetMs
        requestTimeoutMs: root.issRequestTimeoutMs
        store: root.issStore

        onShownChanged: scheduler.boost(0)
        onFailedChanged: if (root.issView !== "") scheduler.boost(0)
    }

    // The Sun drawn instead of the Earth (shaders/sun.frag): upstream's camera-facing disc with limb
    // darkening and the granulation (its phase from the scheduler's instant, bodylook.mjs sunPhase),
    // or the picture of the disc, and the corona out to 3.2 solar radii, in one pass over the
    // corona's bounding box (globeRect). Declared after the night sky, so the disc covers the stars
    // and the corona is blended over them with upstream's alpha. Shown from the first scheduler update
    // that finds the Sun's maps requested and no local picture pending; drawn only from the scheduler's
    // updates (its phase and the picture's disc change only there). The picture is sampled from the
    // layer's front image, which is Ready whenever a disc is latched.
    ShaderEffect {
        id: sunEffect
        objectName: "sunEffect"

        x: root.globeRect.x
        y: root.globeRect.y
        width: root.globeRect.width
        height: root.globeRect.height
        visible: priv.bodyShown && priv.body === "sun" && priv.mapsBody === "sun" && root.globeRect.width > 0
            && root.globeRect.height > 0 && root.texturesReady
        blending: true
        fragmentShader: Qt.resolvedUrl("../shaders/sun.frag.qsb")

        property vector3d camPos: root.vector3(root.frame.camPos)
        property vector3d camForward: root.vector3(root.frame.camForward)
        property vector3d camRight: root.vector3(root.frame.camRight)
        property vector3d camUp: root.vector3(root.frame.camUp)
        property vector4d planeMap: Qt.vector4d(root.frame.planeMap.x, root.frame.planeMap.y, root.frame.planeMap.z, root.frame.planeMap.w)
        property real planePerPixel: root.frame.planePerPixel
        // The granulation's phase at the scheduler's instant (seconds modulo 100 000), so it changes
        // only with an update and stands still while paused.
        property real phase: BodyLook.sunPhase(scheduler.timeMs)
        property real hasImage: priv.sunImageDiscShown !== null && sunLayer.front.status === Image.Ready ? 1 : 0
        property vector2d imageCenter: priv.sunImageDiscShown !== null
            ? Qt.vector2d(priv.sunImageDiscShown.center[0], priv.sunImageDiscShown.center[1]) : Qt.vector2d(0.5, 0.5)
        property real imageRadius: priv.sunImageDiscShown !== null ? priv.sunImageDiscShown.radius : 0
        // At most the centre of the picture's last row: the texture goes on below it (imageShare).
        property real imageMaxV: priv.sunImageDiscShown !== null
            ? Math.min(priv.sunImageDiscShown.maxV, 1 - 0.5 / priv.sunImageDiscShown.height) : 1
        property real imageShare: sunLayer.pictureShare
        property Image sunImage: sunLayer.front
    }
}
