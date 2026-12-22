// SPDX-License-Identifier: MIT
// Headless pixel assertions of the Moon and the planets in the night sky (the assembled EarthView,
// build/package, see tools/build.sh) in a 960×540 landscape and a 540×960 portrait frame, with
// cloud mode "off", motion "fixed" and a frozen clock. Scenarios (a)–(d) compare the view with the
// night sky off and on, or measure the Moon's disc against skybodies.mjs:
// (a) the Moon at the Earth's limb: pixels change outside the Earth's disc, none whose centre ray
//     hits the Earth (m² < 0.995);
// (b) the Moon's phase and orientation on a uniform grey Moon map
//     (build/render/fixtures/moon-grey.png): its lit share against the illuminated fraction seen
//     from the camera, the direction of its bright limb against the projected Sun direction;
// (c) a planet point: its light's centroid at planetPoints()' place, its summed light against the
//     star image's flux, four times the flux at sizeScale 2;
// (d) a planet behind the Earth changes no pixel;
// (e) the Moon map only in the body sampler (the ring sampler reads an Image without a source),
//     and its filtering kept after another effect reads the same map unfiltered through its ring
//     sampler: the shipped Moon map, the same view grabbed before and after two frames of that
//     effect, no pixel differs.
// The assertion views show the black Milky Way map (build/render/fixtures/milkyway-black.ktx), so
// the stars, the planets and the Moon are measured alone. The reference cases render at 320×180
// and 180×320 with the shipped maps and save build/render/sky-bodies-<case>-<orientation>.png,
// which tools/render-test.sh compares with tests/render/reference/. Every measured value is
// logged. See docs/renderer.md "The Moon and the planets" and docs/development.md.
import QtQuick
import QtTest
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/astronomy.mjs" as Astronomy
import "../../build/package/contents/ui/sky.mjs" as Sky
import "../../build/package/contents/ui/skybodies.mjs" as SkyBodies

// TestCase itself is invisible, so the views under test are parented to this visible root,
// which is large enough for both orientations.
Item {
    id: root

    width: 960
    height: 960

    TestCase {
        id: testCase

        name: "SkyBodies"
        when: windowShown

        readonly property var orientations: [
            { name: "landscape", width: 960, height: 540 },
            { name: "portrait", width: 540, height: 960 }
        ]
        readonly property var referenceSizes: [
            { name: "landscape", width: 320, height: 180 },
            { name: "portrait", width: 180, height: 320 }
        ]
        readonly property real deg: Math.PI / 180
        // The design's scenes: the Moon at the limb (Whole Earth over 0° N 0° E), Sydney (Whole
        // Earth with Venus and Jupiter, the Moon behind the Earth) and Prague (Horizon at night with
        // the Moon, Mars and Jupiter).
        readonly property var limbScene: ({ time: Date.parse("2026-01-23T02:45:00Z"), view: "wholeEarth", lat: 0, lon: 0 })
        readonly property var sydneyScene: ({ time: Date.parse("2026-05-19T17:00:00Z"), view: "wholeEarth", lat: -33.87, lon: 151.21 })
        readonly property var pragueScene: ({ time: Date.parse("2026-09-06T20:30:00Z"), view: "horizon", lat: 50.09, lon: 14.40 })
        readonly property string blackMilkyWay: Qt.resolvedUrl("../../build/render/fixtures/milkyway-black.ktx").toString()
        readonly property string greyMoon: Qt.resolvedUrl("../../build/render/fixtures/moon-grey.png").toString()
        // grabImage(item) grabs the window region, so the view to grab is raised above the others.
        property int zTop: 1

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        // --- Helpers ------------------------------------------------------------------

        function wrap180(a) {
            return ((a % 360) + 540) % 360 - 180;
        }

        // An sRGB channel value (0–255) as linear light.
        function lin(v) {
            const c = v / 255;
            return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
        }

        function fmt(v) {
            return Number(v).toFixed(4);
        }

        // Creates an EarthView of the given size and properties, raised above the other views, and
        // waits until it is drawn (with the night sky ready when it is on). With globeOut, the globe
        // is out of the frame: the view waits for its textures only.
        function create(props, size, globeOut) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            frameSpy.target = root.Window.window;
            verify(frameSpy.valid, "the test window does not expose frameSwapped");
            const initial = Object.assign({ z: ++zTop, width: size.width, height: size.height, motion: "fixed", timeScale: 0,
                cloudMode: "off", nightSky: false, milkyWayMap: blackMilkyWay }, props);
            if (props.time !== undefined) {
                initial.clockStart = props.time;
                delete initial.time;
            }
            const view = createTemporaryObject(component, root, initial);
            verify(view, "EarthView could not be instantiated");
            tryVerify(() => globeOut ? view.texturesReady : view.ready, 30000, "the view did not become ready");
            const effect = findChild(view, "earthEffect");
            verify(effect.status !== ShaderEffect.Error, "shader error: " + effect.log);
            verify(globeOut ? !effect.visible : effect.visible, "the globe is " + (globeOut ? "out of" : "in") + " the frame");
            waitSky(view);
            return view;
        }

        // Two rendered frames after the view's last change.
        function frames(view) {
            for (let i = 0; i < 2; ++i) {
                frameSpy.clear();
                view.boost(0);
                frameSpy.wait(10000);
            }
        }

        // Waits until the view's night sky is drawn (on), with its Milky Way map and its Moon map
        // settled (not loading and, once loaded, shown by an update), or unloaded (off), then for two
        // frames.
        function waitSky(view) {
            if (view.nightSky) {
                tryVerify(() => findChild(view, "nightSky") !== null && findChild(view, "nightSky").ready, 30000,
                    "the night sky did not become ready");
                const milkyWay = findChild(view, "milkyWay"), milkyWayImage = findChild(view, "milkyWayImage");
                tryVerify(() => milkyWayImage.status !== Image.Loading && (milkyWayImage.status !== Image.Ready || milkyWay.shown),
                    30000, "the Milky Way map did not settle");
                const bodies = findChild(view, "skyBodies");
                tryVerify(() => bodies.settled, 30000, "the Moon map did not settle");
                if (view.skyLabels)
                    tryVerify(() => findChild(view, "skyLabels") !== null && findChild(view, "skyLabels").ready, 30000,
                        "the constellations did not become ready");
            } else
                tryVerify(() => findChild(view, "nightSky") === null, 5000, "the night sky is still loaded");
            frames(view);
        }

        function setSky(view, on) {
            view.nightSky = on;
            waitSky(view);
        }

        function grab(view) {
            view.z = ++zTop;
            frames(view);
            const image = grabImage(view);
            compare(image.width, view.width, "grabbed image width");
            compare(image.height, view.height, "grabbed image height");
            return image;
        }

        // The ray through the centre of pixel (x, y): its closest approach to the Earth's centre
        // (tca along the ray, m from the centre), as shaders/earth.frag.
        function pixelRay(params, size, x, y) {
            const cam = Camera.cameraBasis(params), frame = Camera.frameGeometry(params, size.width, size.height);
            const f = frame.focal;
            const a = (x + 0.5 - frame.centerX) / f, b = (frame.centerY - y - 0.5) / f;
            const qx = cam.forward.x + a * cam.right.x + b * cam.up.x;
            const qy = cam.forward.y + a * cam.right.y + b * cam.up.y;
            const qz = cam.forward.z + a * cam.right.z + b * cam.up.z;
            const l = Math.sqrt(qx * qx + qy * qy + qz * qz);
            const p = cam.position;
            const tca = -(p.x * qx + p.y * qy + p.z * qz) / l;
            return { tca: tca, m2: Math.max(p.x * p.x + p.y * p.y + p.z * p.z - tca * tca, 0) };
        }

        function changed(a, b, x, y) {
            return a.red(x, y) !== b.red(x, y) || a.green(x, y) !== b.green(x, y) || a.blue(x, y) !== b.blue(x, y);
        }

        function sunAt(t) {
            const s = Astronomy.subsolarOfDate(t);
            return Astronomy.latLonToVec(s.lat, s.lon);
        }

        // The light added in the square window of half-width w around (x, y): on minus off as the
        // mean of the linear R, G and B, its sum and centroid (pixel centres).
        function windowLight(on, off, x, y, w) {
            const cx = Math.floor(x), cy = Math.floor(y);
            let sum = 0, sx = 0, sy = 0;
            for (let yy = cy - w; yy <= cy + w; ++yy) {
                for (let xx = cx - w; xx <= cx + w; ++xx) {
                    const v = (lin(on.red(xx, yy)) - lin(off.red(xx, yy)) + lin(on.green(xx, yy)) - lin(off.green(xx, yy))
                        + lin(on.blue(xx, yy)) - lin(off.blue(xx, yy))) / 3;
                    sum += v;
                    sx += v * (xx + 0.5);
                    sy += v * (yy + 0.5);
                }
            }
            return { sum: sum, x: sx / sum, y: sy / sum };
        }

        function initTestCase() {
            console.log("GraphicsInfo: api " + GraphicsInfo.api + ", OpenGL " + GraphicsInfo.majorVersion + "."
                + GraphicsInfo.minorVersion + ", profile " + GraphicsInfo.profile);
        }

        // No view of this test made a live-cloud request: every view has cloudMode "off".

        // --- (a) The Moon at the Earth's limb ------------------------------------------------

        function test_limb_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        function test_limb(data) {
            const view = create(limbScene, data.size);
            const off = grab(view);
            setSky(view, true);
            const bodies = findChild(view, "skyBodies");
            verify(bodies.moonDrawn, "the Moon is drawn");
            const on = grab(view);
            const params = view.cameraParams, rect = bodies.moon.rect;
            let inside = 0, insideChanged = 0, outsideChanged = 0, moonOutside = 0, moonInside = 0;
            for (let y = 0; y < data.size.height; ++y) {
                for (let x = 0; x < data.size.width; ++x) {
                    const ray = pixelRay(params, data.size, x, y);
                    const onEarth = ray.tca > 0 && ray.m2 < 0.995;
                    const inRect = x >= rect.x && x < rect.x + rect.width && y >= rect.y && y < rect.y + rect.height;
                    const c = changed(on, off, x, y);
                    if (onEarth) {
                        ++inside;
                        if (c)
                            ++insideChanged;
                        if (inRect)
                            ++moonInside;
                    } else if (c) {
                        ++outsideChanged;
                        if (inRect)
                            ++moonOutside;
                    }
                }
            }
            console.log("skybodies (a) " + data.tag + ": Moon rect " + JSON.stringify(rect) + "; pixels on the Earth's disc (m² < 0.995) "
                + inside + ", of them in the Moon's rect " + moonInside + ", changed " + insideChanged + "; pixels changed outside the disc "
                + outsideChanged + ", of them in the Moon's rect " + moonOutside);
            verify(moonInside > 0, "the Moon's rect reaches over the Earth's disc (the Moon is at the limb)");
            compare(insideChanged, 0, "pixels of the Earth's disc changed");
            verify(moonOutside >= 20, "the Moon changes pixels outside the Earth's disc: " + moonOutside);
        }

        // --- (b) The Moon's phase and orientation --------------------------------------------

        // A camera above the sub-lunar point looking away from the Earth (pitch 180°) at 6 Earth
        // radii, with a 3° field of view, so the Moon is about 100 px across; shifted off the frame
        // centre so that its edges do not run along 2×2 quad boundaries.
        function moonCamera(t) {
            const m = Astronomy.moonFromEarth(t);
            const fov = 3;
            return { time: t, lat: m.lat, lon: m.lon, zoom: Math.tan(Math.asin(1 / 6)) / Math.tan(fov / 2 * deg), pitch: 180,
                heading: 0, tilt: 0, fov: fov, shiftX: 0.071, shiftY: 0.053 };
        }

        function test_phase_data() {
            const rows = [];
            for (const phase of [{ name: "crescent", t: Date.parse("2026-01-22T12:00:00Z") },
                    { name: "gibbous", t: Date.parse("2026-01-29T12:00:00Z") }])
                for (const o of orientations)
                    rows.push({ tag: phase.name + "-" + o.name, t: phase.t, size: o });
            return rows;
        }

        function test_phase(data) {
            const view = create(Object.assign({ nightSky: true, skyMoonMap: greyMoon }, moonCamera(data.t)), data.size, true);
            const bodies = findChild(view, "skyBodies");
            verify(bodies.moonDrawn, "the Moon is drawn");
            const image = grab(view);
            const moon = SkyBodies.skyMoon({ camera: view.cameraParams, width: data.size.width, height: data.size.height,
                timeMs: data.t, sunDirection: sunAt(data.t) });
            verify(moon.radiusPx >= 20, "the Moon is at least 40 px across: " + 2 * moon.radiusPx);
            // The disc's pixels (centre at least 1 px inside the limb), lit where the light is
            // above the night side's.
            const c = moon.centre, r = moon.radiusPx - 1;
            let disc = 0, lit = 0, sx = 0, sy = 0, maxValue = 0;
            const values = [];
            for (let y = Math.floor(c.y - r); y <= Math.ceil(c.y + r); ++y) {
                for (let x = Math.floor(c.x - r); x <= Math.ceil(c.x + r); ++x) {
                    if (Math.hypot(x + 0.5 - c.x, y + 0.5 - c.y) > r)
                        continue;
                    const v = (lin(image.red(x, y)) + lin(image.green(x, y)) + lin(image.blue(x, y))) / 3;
                    values.push({ x: x, y: y, v: v });
                    maxValue = Math.max(maxValue, v);
                }
            }
            for (const p of values) {
                ++disc;
                if (p.v > 0.1 * maxValue) {
                    ++lit;
                    sx += p.x + 0.5 - c.x;
                    sy += p.y + 0.5 - c.y;
                }
            }
            const share = lit / disc;
            // The Sun's direction projected on the screen at the Moon: the image of a point a little
            // towards the Sun from the Moon's centre.
            const M = Astronomy.moonPositionEarthFixed(data.t), sun = sunAt(data.t);
            const a = Camera.projectToScreen(M, view.cameraParams, data.size.width, data.size.height);
            const b = Camera.projectToScreen({ x: M.x + 0.01 * sun.x, y: M.y + 0.01 * sun.y, z: M.z + 0.01 * sun.z }, view.cameraParams,
                data.size.width, data.size.height);
            const sunAngle = Math.atan2(b.y - a.y, b.x - a.x) / deg;
            const limbAngle = Math.atan2(sy, sx) / deg;
            const angleError = Math.abs(wrap180(limbAngle - sunAngle));
            console.log("skybodies (b) " + data.tag + ": Moon " + fmt(2 * moon.radiusPx) + " px across, phase angle "
                + fmt(moon.phaseAngleDeg) + "°; lit share " + fmt(share) + " of " + disc + " px against the illuminated fraction "
                + fmt(moon.illuminatedFraction) + "; bright side towards " + fmt(limbAngle) + "°, the Sun towards " + fmt(sunAngle)
                + "° (error " + fmt(angleError) + "°)");
            verify(Math.abs(share - moon.illuminatedFraction) <= 0.03, "lit share " + share + " against " + moon.illuminatedFraction);
            verify(angleError <= 0.5, "bright limb direction off by " + angleError + "°");
        }

        // --- (c) A planet point ---------------------------------------------------------------

        function test_planetPoint_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        function test_planetPoint(data) {
            const view = create(sydneyScene, data.size);
            const off = grab(view);
            setSky(view, true);
            const nightSky = findChild(view, "nightSky"), bodies = findChild(view, "skyBodies");
            const venus = bodies.planets.find(p => p.name === "venus");
            verify(venus.drawn && venus.inFrame, "Venus is drawn");
            verify(findChild(view, "skyPlanet:venus").visible, "Venus' item is visible");
            const one = grab(view);
            const w = Math.ceil(venus.image.radius) + 1;
            const light = windowLight(one, off, venus.x, venus.y, w);
            const colour = (venus.colour[0] + venus.colour[1] + venus.colour[2]) / 3;
            const expected = venus.image.flux * colour;
            // The same at sizeScale 2.
            nightSky.sizeScale = 2;
            frames(view);
            tryVerify(() => bodies.planets.find(p => p.name === "venus").image.size > venus.image.size * 1.9, 5000, "sizeScale 2 applied");
            const venus2 = bodies.planets.find(p => p.name === "venus");
            const two = grab(view);
            const light2 = windowLight(two, off, venus2.x, venus2.y, Math.ceil(venus2.image.radius) + 1);
            const ratio = light2.sum / light.sum;
            console.log("skybodies (c) " + data.tag + ": Venus at (" + fmt(venus.x) + ", " + fmt(venus.y) + "), light centroid ("
                + fmt(light.x) + ", " + fmt(light.y) + "); summed light " + fmt(light.sum) + " against flux × colour " + fmt(expected)
                + " (ratio " + fmt(light.sum / expected) + "); at sizeScale 2 " + fmt(light2.sum) + " (ratio " + fmt(ratio) + ")");
            verify(Math.abs(light.x - venus.x) <= 0.05 && Math.abs(light.y - venus.y) <= 0.05, "centroid off the point");
            verify(Math.abs(light.sum / expected - 1) <= 0.1, "summed light against the flux: " + light.sum / expected);
            verify(ratio >= 3.6 && ratio <= 4.4, "flux with the area: " + ratio);
        }

        // --- (d) A planet behind the Earth ------------------------------------------------------

        function test_planetBehindEarth() {
            const size = orientations[0], t = sydneyScene.time;
            const p = SkyBodies.bodyEarthFixed("jupiter", t);
            const r = Math.sqrt(p.x * p.x + p.y * p.y + p.z * p.z);
            const props = { time: t, view: "wholeEarth", lat: -Math.asin(p.y / r) / deg, lon: Math.atan2(p.z, -p.x) / deg, tilt: 0 };
            const view = create(props, size);
            const off = grab(view);
            setSky(view, true);
            const bodies = findChild(view, "skyBodies");
            const jupiter = bodies.planets.find(q => q.name === "jupiter");
            verify(!jupiter.drawn && jupiter.inFrame, "Jupiter lies behind the Earth in the frame");
            verify(!findChild(view, "skyPlanet:jupiter").visible, "Jupiter's item is hidden");
            const on = grab(view);
            const w = Math.ceil(jupiter.image.radius) + 1;
            let changedPixels = 0;
            for (let y = Math.floor(jupiter.y) - w; y <= Math.floor(jupiter.y) + w; ++y)
                for (let x = Math.floor(jupiter.x) - w; x <= Math.floor(jupiter.x) + w; ++x)
                    if (changed(on, off, x, y))
                        ++changedPixels;
            console.log("skybodies (d): Jupiter behind the Earth at (" + fmt(jupiter.x) + ", " + fmt(jupiter.y) + "): " + changedPixels
                + " pixels changed in its window");
            compare(changedPixels, 0, "pixels changed behind the Earth");
        }

        // --- (e) The Moon map only in the body sampler ------------------------------------------

        // A view with the Moon drawn from the shipped map (1024×512, minified to a disc of about
        // 100 px across): the gibbous Moon of the phase case.
        function shippedMoonView(size) {
            const view = create(Object.assign({ nightSky: true }, moonCamera(Date.parse("2026-01-29T12:00:00Z"))), size, true);
            const moon = findChild(view, "skyMoon");
            tryVerify(() => findChild(view, "skyBodies").moonDrawn && moon.visible, 30000, "the Moon is not drawn");
            verify(moon.status !== ShaderEffect.Error, "Moon shader error: " + moon.log);
            return view;
        }

        function test_moonMapOnlyInTheBodySampler_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // The night sky's Moon binds its map to the body sampler of shaders/body.frag and an Image
        // without a source to the ring sampler (Qt's dummy texture), never the map to both.
        function test_moonMapOnlyInTheBodySampler(data) {
            const view = shippedMoonView(data.size);
            const moon = findChild(view, "skyMoon");
            verify(moon.bodyMap === findChild(view, "skyMoonImage"), "the body sampler reads the Moon map");
            compare(moon.bodyMap.status, Image.Ready, "the Moon map is loaded");
            verify(moon.ringMap !== moon.bodyMap, "the ring sampler reads the Moon map");
            const ring = findChild(view, "skyMoonRingImage");
            verify(ring !== null, "the night sky's Moon has a ring Image");
            verify(moon.ringMap === ring, "the ring sampler reads the night sky's Moon's ring Image");
            compare(String(moon.ringMap.source), "", "the ring Image holds no source");
            compare(moon.ringMap.status, Image.Null, "the ring Image holds no image");
        }

        // A ShaderEffect with shaders/body.frag that reads `other` in its body sampler and `source`
        // unfiltered (smooth: false) in its ring sampler; the uniforms are zero.
        Component {
            id: unfilteredRingEffect

            ShaderEffect {
                property alias other: otherMap.source
                property alias source: unfilteredMap.source
                property Image bodyMap: otherMap
                property Image ringMap: unfilteredMap
                property vector3d camPos
                property vector3d camForward
                property vector3d camRight
                property vector3d camUp
                property vector4d planeMap
                property real planePerPixel
                property vector3d sunDir
                property vector2d mapTexSize
                property real mapHalves
                property vector3d ambient
                property real rough
                property vector3d earthPos
                property real earthRadius
                property real lunarEclipseOn
                property vector3d shadowPos
                property vector3d shadowSunDir
                property real shadowRadius
                property real shadowSunRadius
                property vector3d haloColor
                property real haloAmt
                property real ringInner
                property real ringOuter
                property real flowAmt
                property real flowTime
                property vector3d vortex

                fragmentShader: Qt.resolvedUrl("../../build/package/contents/shaders/body.frag.qsb")

                Image {
                    id: otherMap
                    visible: false
                }

                Image {
                    id: unfilteredMap
                    visible: false
                    smooth: false
                    mipmap: true
                }
            }
        }

        function test_moonMapFilteringAfterAnotherUse_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // The night sky's Moon draws its map with its own filtering also after a ShaderEffect with
        // shaders/body.frag read the same map unfiltered in its ring sampler: the same view grabs the
        // same picture before and after two frames of that effect. (Qt Quick shares one texture per
        // loaded map, and OpenGL keeps the sampling with the texture.)
        function test_moonMapFilteringAfterAnotherUse(data) {
            const view = shippedMoonView(data.size);
            // The shipped map: its halves side by side, on one side at least half of a 4K window's
            // 4096×4096 texture atlas, which keeps it out of the atlas.
            compare(findChild(view, "skyMoonImage").sourceSize, Qt.size(2048, 256));
            const before = grab(view);
            view.visible = false;
            const effect = createTemporaryObject(unfilteredRingEffect, root, { width: 64, height: 64, other: greyMoon,
                source: findChild(view, "skyMoonImage").source });
            verify(effect, "the ShaderEffect could not be instantiated");
            tryVerify(() => effect.bodyMap.status === Image.Ready && effect.ringMap.status === Image.Ready, 30000,
                "the maps did not load");
            verify(effect.status !== ShaderEffect.Error, "shader error: " + effect.log);
            for (let i = 0; i < 2; ++i) {
                frameSpy.clear();
                effect.update();
                frameSpy.wait(10000);
            }
            effect.visible = false;
            view.visible = true;
            const after = grab(view);
            let differing = 0, maxDiff = 0;
            for (let y = 0; y < before.height; ++y)
                for (let x = 0; x < before.width; ++x) {
                    const d = Math.max(Math.abs(before.red(x, y) - after.red(x, y)), Math.abs(before.green(x, y) - after.green(x, y)),
                        Math.abs(before.blue(x, y) - after.blue(x, y)));
                    if (d > 0)
                        ++differing;
                    maxDiff = Math.max(maxDiff, d);
                }
            console.log("skybodies (e) " + data.tag + ": Moon map filtering after another use: " + differing + " pixels differ, max "
                + maxDiff);
            compare(differing, 0, "the view drew the Moon map with another filtering");
        }

        // --- References ---------------------------------------------------------------------

        function test_reference_data() {
            const rows = [];
            const cases = [
                { name: "prague-horizon", scene: pragueScene, extra: {} },
                { name: "sydney-whole-earth", scene: sydneyScene, extra: {} },
                { name: "moon-at-limb", scene: limbScene, extra: {} },
                { name: "prague-horizon-names", scene: pragueScene, extra: { skyLabels: true } }
            ];
            for (const c of cases)
                for (const o of referenceSizes)
                    rows.push({ tag: c.name + "-" + o.name, props: Object.assign({ nightSky: true, milkyWayMap: Qt.resolvedUrl(
                        "../../build/package/contents/textures/milkyway.ktx").toString() }, c.scene, c.extra), size: o });
            return rows;
        }

        function test_reference(data) {
            const view = create(data.props, data.size);
            const bodies = findChild(view, "skyBodies");
            const image = grab(view);
            const drawn = bodies.planets.filter(p => p.drawn && p.inFrame).map(p => p.name);
            const labels = findChild(view, "skyLabels");
            const names = labels ? labels.shownIds.filter(id => id.indexOf("body:") === 0) : [];
            console.log("skybodies reference " + data.tag + ": Moon " + (bodies.moonDrawn ? "drawn " + JSON.stringify(bodies.moon.rect)
                : "not drawn") + "; planets " + (drawn.join(", ") || "none") + (labels ? "; names " + (names.join(", ") || "none") : ""));
            for (const id of names)
                verify(findChild(view, "skyText:" + id).visible, id + "'s text is visible");
            image.save(localPath("../../build/render/sky-bodies-" + data.tag + ".png"));
        }

        function localPath(relative) {
            const url = Qt.resolvedUrl(relative).toString();
            return decodeURIComponent(url.replace(/^file:\/\//, ""));
        }
    }
}
