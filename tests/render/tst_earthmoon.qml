// SPDX-License-Identifier: MIT
// Headless pixel assertions of the Earth & Moon view (the assembled EarthView, build/package, see
// tools/build.sh) with motion "fixed" and a frozen clock:
// (a) geometry, 1920×1080 and 1080×1920 at a gibbous Moon and at a crescent, clouds off, the night
//     sky off, the grey fixture maps (the Earth's night side lit by its lights, a grey Moon): the
//     Moon's disc (both instants) and the Earth's (the crescent, where the camera sees the Earth's
//     night side) measured in the grab against camera.mjs projectToScreen of the view's camera,
//     the two items' rects apart, and the Earth's limb profile along the horizontal through its
//     centre;
// (b) the stars do not show through the Moon: a crescent in deep night with a white Milky Way map
//     (build/render/fixtures/milkyway-white.ktx), the night sky on and off: every pixel fully on
//     the Moon's disc is identical, the sky around it differs;
// (c) a total lunar eclipse on the view's Moon: the eclipse input on and off at the greatest
//     eclipse of 2025-03-14 darkens and reddens the disc and changes nothing else; at the full Moon
//     of 2025-04-13 both grabs are identical;
// (d) the same eclipse on the night sky's Moon: a camera looking at the Moon from the sub-lunar
//     point during the totality;
// (e) the view's Moon map only in the body sampler (the ring sampler reads an Image without a
//     source), and its filtering kept after another effect reads the same map unfiltered through
//     its ring sampler: the shipped Moon map, the same view grabbed before and after two frames of
//     that effect, no pixel differs.
// The assertion grabs are saved in build/render/earth-moon-4k/ (not compared with references). The
// reference cases render at 960×540 and 540×960 with the shipped maps, the bundled clouds and the
// night sky on, and save build/render/earth-moon-<case>-<orientation>.png, which
// tools/render-test.sh compares with tests/render/reference/. Every measured value is logged. See
// docs/renderer.md "The Earth & Moon view" and docs/development.md.
import QtQuick
import QtTest
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/astronomy.mjs" as Astronomy
import "../../build/package/contents/ui/skybodies.mjs" as SkyBodies

// TestCase itself is invisible, so the views under test are parented to this visible root, which
// is large enough for both orientations.
Item {
    id: root

    width: 1920
    height: 1920

    TestCase {
        id: testCase

        name: "EarthMoon"
        when: windowShown

        readonly property var assertionSizes: [
            { name: "landscape", width: 1920, height: 1080 },
            { name: "portrait", width: 1080, height: 1920 }
        ]
        readonly property var referenceSizes: [
            { name: "landscape", width: 960, height: 540 },
            { name: "portrait", width: 540, height: 960 }
        ]
        readonly property real deg: Math.PI / 180
        readonly property real gibbous: Date.parse("2026-01-29T18:00:00Z")
        // A crescent whose camera is in deep night (sky.mjs exposureAt at the camera: deep 1).
        readonly property real crescent: Date.parse("2026-01-21T18:00:00Z")
        // The greatest eclipse of the total lunar eclipse of 2025-03-14 (NASA) and the full Moon of
        // 2025-04-13 without an eclipse.
        readonly property real eclipse: Date.parse("2025-03-14T06:58:41.7Z")
        readonly property real fullMoon: Date.parse("2025-04-13T00:22:00Z")
        // The disc's mean linear luminance in totality against outside it: the measured largest
        // ratio rounded up.
        readonly property real totalityRatioBound: 0.05
        // grabImage(item) grabs the window region, so the view to grab is raised above the others.
        property int zTop: 1

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        // --- Helpers ------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/render/fixtures/" + name).toString();
        }

        function lin(v) {
            const c = v / 255;
            return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
        }

        function luminance(image, x, y) {
            return 0.2126 * lin(image.red(x, y)) + 0.7152 * lin(image.green(x, y)) + 0.0722 * lin(image.blue(x, y));
        }

        function fmt(v) {
            return Number(v).toFixed(3);
        }

        function sunAt(t) {
            const s = Astronomy.subsolarOfDate(t);
            return Astronomy.latLonToVec(s.lat, s.lon);
        }

        function same(a, b, x, y) {
            return a.red(x, y) === b.red(x, y) && a.green(x, y) === b.green(x, y) && a.blue(x, y) === b.blue(x, y);
        }

        // Creates an Earth & Moon view of the given size and properties, raised above the other
        // views; maps replaces any of the globe's textures { day, night, normalSpecular }. Waits until
        // the globe, the night sky (when on) and the view's Moon are drawn.
        function create(props, size, maps) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            frameSpy.target = root.Window.window;
            verify(frameSpy.valid, "the test window does not expose frameSwapped");
            const initial = Object.assign({ z: ++zTop, width: size.width, height: size.height, view: "earthMoon", motion: "fixed",
                timeScale: 0, cloudMode: "off", nightSky: false }, props);
            if (props.time !== undefined) {
                initial.clockStart = props.time;
                delete initial.time;
            }
            const view = createTemporaryObject(component, root, initial);
            verify(view, "EarthView could not be instantiated");
            const names = { day: "dayMapImage", night: "nightMapImage", normalSpecular: "normalSpecularImage" };
            for (const key in names)
                if (maps && maps[key])
                    findChild(view, names[key]).source = maps[key];
            const clouds = findChild(view, "cloudLayer");
            tryVerify(() => view.ready && (view.cloudMode === "off" || clouds.front.status === Image.Ready)
                && Object.keys(names).every(k => findChild(view, names[k]).status === Image.Ready
                    && (!maps || !maps[k] || findChild(view, names[k]).source.toString() === maps[k])), 60000, "the view did not become ready");
            verify(findChild(view, "earthEffect").status !== ShaderEffect.Error, "globe shader error");
            if (view.nightSky) {
                tryVerify(() => findChild(view, "nightSky") !== null && findChild(view, "nightSky").ready, 30000, "the night sky did not become ready");
                const milkyWay = findChild(view, "milkyWay"), milkyWayImage = findChild(view, "milkyWayImage");
                tryVerify(() => milkyWayImage.status !== Image.Loading && (milkyWayImage.status !== Image.Ready || milkyWay.shown),
                    30000, "the Milky Way map did not settle");
                tryVerify(() => findChild(view, "skyBodies").settled, 30000, "the night sky's Moon map did not settle");
            }
            const moon = findChild(view, "viewMoon");
            tryVerify(() => moon.visible, 30000, "the view's Moon is not drawn");
            verify(moon.status !== ShaderEffect.Error, "Moon shader error: " + moon.log);
            return view;
        }

        function frames(view) {
            for (let i = 0; i < 2; ++i) {
                frameSpy.clear();
                view.boost(0);
                frameSpy.wait(10000);
            }
        }

        function grab(view, saveAs) {
            view.z = ++zTop;
            frames(view);
            const image = grabImage(view);
            compare(image.width, view.width, "grabbed image width");
            compare(image.height, view.height, "grabbed image height");
            if (saveAs)
                image.save(localPath("../../build/render/earth-moon-4k/" + saveAs + ".png"));
            return image;
        }

        // The pixels of a thresholded disc around (cx, cy) within the window of half-width w:
        // { count, x, y, radius } with the centroid of the pixel centres and the radius of a disc of
        // the same area.
        function disc(image, cx, cy, w, threshold) {
            let n = 0, sx = 0, sy = 0;
            for (let y = Math.max(0, Math.floor(cy - w)); y <= Math.min(image.height - 1, Math.ceil(cy + w)); ++y)
                for (let x = Math.max(0, Math.floor(cx - w)); x <= Math.min(image.width - 1, Math.ceil(cx + w)); ++x)
                    if (luminance(image, x, y) > threshold) {
                        ++n;
                        sx += x + 0.5;
                        sy += y + 0.5;
                    }
            return { count: n, x: sx / n, y: sy / n, radius: Math.sqrt(n / Math.PI) };
        }

        // The sRGB value (0–1, mean of R, G, B) at a point of the grab, bilinear between pixel centres.
        function valueAt(image, x, y) {
            const x0 = Math.floor(x - 0.5), y0 = Math.floor(y - 0.5), fx = x - 0.5 - x0, fy = y - 0.5 - y0;
            const v = (xx, yy) => xx < 0 || yy < 0 || xx >= image.width || yy >= image.height ? 0
                : (image.red(xx, yy) + image.green(xx, yy) + image.blue(xx, yy)) / 765;
            return (v(x0, y0) * (1 - fx) + v(x0 + 1, y0) * fx) * (1 - fy) + (v(x0, y0 + 1) * (1 - fx) + v(x0 + 1, y0 + 1) * fx) * fy;
        }

        // A circle fitted to a body's limb in the grab, around the expected centre (cx, cy) and
        // radius R: along 720 rays the limb is where the value falls to half the level just inside
        // it (the mean over the last max(6 px, R/10) to 1.5 px inside) (premultiplied output: half coverage), on rays whose level inside is visible and with
        // nothing bright beyond the limb (no atmosphere glow); then a least-squares circle (Kåsa).
        // { x, y, radius, rays }.
        function limbFit(image, cx, cy, R) {
            const pts = [];
            for (let k = 0; k < 720; ++k) {
                const th = k / 720 * 2 * Math.PI, ux = Math.cos(th), uy = Math.sin(th);
                const at = (r) => valueAt(image, cx + r * ux, cy + r * uy);
                let inner = 0, n = 0;
                for (let r = R - Math.max(6, 0.1 * R); r <= R - 1.5; r += 0.5) {
                    inner += at(r);
                    ++n;
                }
                inner /= n;
                let beyond = 0;
                for (let r = R + 2; r <= 1.15 * R + 2; r += 0.5)
                    beyond = Math.max(beyond, at(r));
                if (inner < 0.03 || beyond > 0.1 * inner)
                    continue;
                let prev = at(R - 2), found = -1;
                for (let r = R - 2 + 0.125; r <= R + 2; r += 0.125) {
                    const v = at(r);
                    if (v < inner / 2 && prev >= inner / 2) {
                        found = r - 0.125 + 0.125 * (prev - inner / 2) / (prev - v);
                        break;
                    }
                    prev = v;
                }
                if (found > 0)
                    pts.push({ x: cx + found * ux, y: cy + found * uy });
            }
            // Kåsa: x² + y² + D x + E y + F = 0 by least squares.
            let sxx = 0, sxy = 0, syy = 0, sx = 0, sy = 0, sz = 0, sxz = 0, syz = 0;
            const n = pts.length;
            for (const p of pts) {
                const x = p.x - cx, y = p.y - cy, z = x * x + y * y;
                sxx += x * x; sxy += x * y; syy += y * y; sx += x; sy += y; sz += z; sxz += x * z; syz += y * z;
            }
            // Normal equations for [D, E, F].
            const A = [[sxx, sxy, sx], [sxy, syy, sy], [sx, sy, n]], b = [-sxz, -syz, -sz];
            const det = (m) => m[0][0] * (m[1][1] * m[2][2] - m[1][2] * m[2][1]) - m[0][1] * (m[1][0] * m[2][2] - m[1][2] * m[2][0])
                + m[0][2] * (m[1][0] * m[2][1] - m[1][1] * m[2][0]);
            const d = det(A);
            const col = (i) => A.map((row, r) => row.map((v, c) => (c === i ? b[r] : v)));
            const D = det(col(0)) / d, E = det(col(1)) / d, F = det(col(2)) / d;
            const x0 = -D / 2, y0 = -E / 2;
            return { x: cx + x0, y: cy + y0, radius: Math.sqrt(x0 * x0 + y0 * y0 - F), rays: n };
        }

        function initTestCase() {
            console.log("GraphicsInfo: api " + GraphicsInfo.api + ", OpenGL " + GraphicsInfo.majorVersion + "."
                + GraphicsInfo.minorVersion + ", profile " + GraphicsInfo.profile);
        }

        // --- (a) Geometry ---------------------------------------------------------------

        function test_geometry_data() {
            const rows = [];
            for (const scene of [{ name: "gibbous", time: gibbous }, { name: "crescent", time: crescent }])
                for (const o of assertionSizes)
                    rows.push({ tag: scene.name + "-" + o.name, time: scene.time, size: o, earth: scene.name === "crescent" });
            return rows;
        }

        // The Earth's disc is measured where the camera looks at its night side (the crescent): the
        // night map's lights fill the disc up to the limb and the night side has no atmosphere glow.
        // On the day side (the gibbous Moon) the atmosphere's bright rim widens the thresholded disc
        // towards the Sun; it is logged only.
        function test_geometry(data) {
            const maps = { day: fixture("grey.png"), night: fixture("night-grey.png"), normalSpecular: fixture("flat.png") };
            const view = create({ time: data.time, skyMoonMap: fixture("moon-grey.png") }, data.size, maps);
            const image = grab(view, "geometry-" + data.tag);
            const params = view.cameraParams;
            const W = data.size.width, H = data.size.height;
            const earth = Camera.projectToScreen({ x: 0, y: 0, z: 0 }, params, W, H);
            const M = Astronomy.moonPositionEarthFixed(data.time);
            const moonCentre = Camera.projectToScreen(M, params, W, H);
            const focal = Camera.frameGeometry(params, W, H).focal;
            const cam = Camera.cameraBasis(params);
            const dist = (p) => Math.hypot(p.x - cam.position.x, p.y - cam.position.y, p.z - cam.position.z);
            const earthR = Math.tan(Math.asin(1 / dist({ x: 0, y: 0, z: 0 }))) * focal;
            const moonR = Math.tan(Math.asin(SkyBodies.MOON_K / dist(M))) * focal;
            const e = limbFit(image, earth.x, earth.y, earthR);
            const m = limbFit(image, moonCentre.x, moonCentre.y, moonR);
            // The limb profile along the horizontal through the Earth's centre, outwards from 0.95 R.
            const profile = [];
            for (let i = Math.floor(earthR * 0.95); i <= Math.ceil(earthR * 1.06); ++i)
                profile.push(fmt(luminance(image, Math.floor(earth.x + i), Math.floor(earth.y))));
            const moonItem = findChild(view, "viewMoon"), earthItem = findChild(view, "earthEffect");
            const apart = moonItem.x + moonItem.width <= earthItem.x || earthItem.x + earthItem.width <= moonItem.x
                || moonItem.y + moonItem.height <= earthItem.y || earthItem.y + earthItem.height <= moonItem.y;
            console.log("earthmoon (a) " + data.tag + ": Earth's limb circle (" + fmt(e.x) + ", " + fmt(e.y) + ") vs (" + fmt(earth.x) + ", "
                + fmt(earth.y) + "), radius " + fmt(e.radius) + " vs " + fmt(earthR) + " (" + e.rays + " rays); Moon's limb circle ("
                + fmt(m.x) + ", " + fmt(m.y) + ") vs (" + fmt(moonCentre.x) + ", " + fmt(moonCentre.y) + "), radius " + fmt(m.radius)
                + " vs " + fmt(moonR) + " (" + m.rays + " rays); limb profile from 0.95 R: " + profile.join(" "));
            verify(e.rays >= 60 && m.rays >= 60, "too few limb rays");
            verify(Math.hypot(e.x - earth.x, e.y - earth.y) <= 0.5, "the Earth's centre");
            verify(Math.abs(e.radius - earthR) <= 1, "the Earth's radius");
            verify(Math.hypot(m.x - moonCentre.x, m.y - moonCentre.y) <= 0.5, "the Moon's centre");
            verify(Math.abs(m.radius - moonR) <= 1, "the Moon's radius");
            verify(apart, "the Earth's and the Moon's items overlap");
        }

        // --- (b) The stars do not show through the Moon -------------------------------------

        function test_starsBehindTheMoon_data() {
            return assertionSizes.map(o => ({ tag: o.name, size: o }));
        }

        function test_starsBehindTheMoon(data) {
            const view = create({ time: crescent, nightSky: true, milkyWayMap: fixture("milkyway-white.ktx"),
                skyMoonMap: fixture("moon-grey.png") }, data.size);
            const on = grab(view, "stars-on-" + data.tag);
            view.nightSky = false;
            tryVerify(() => findChild(view, "nightSky") === null, 5000, "the night sky is still loaded");
            const off = grab(view, "stars-off-" + data.tag);
            const W = data.size.width, H = data.size.height;
            const moon = SkyBodies.skyMoon({ camera: view.cameraParams, width: W, height: H, timeMs: crescent, sunDirection: sunAt(crescent) });
            const c = moon.centre, r = moon.radiusPx;
            let inside = 0, insideChanged = 0, ring = 0, ringChanged = 0;
            for (let y = Math.floor(c.y - r - 12); y <= Math.ceil(c.y + r + 12); ++y) {
                for (let x = Math.floor(c.x - r - 12); x <= Math.ceil(c.x + r + 12); ++x) {
                    const d = Math.hypot(x + 0.5 - c.x, y + 0.5 - c.y);
                    if (d <= r - 1.5) {
                        ++inside;
                        if (!same(on, off, x, y))
                            ++insideChanged;
                    } else if (d >= r + 2) {
                        ++ring;
                        if (!same(on, off, x, y))
                            ++ringChanged;
                    }
                }
            }
            console.log("earthmoon (b) " + data.tag + ": Moon radius " + fmt(r) + " px; pixels on the disc " + inside + ", changed "
                + insideChanged + "; sky pixels around it " + ring + ", changed " + ringChanged);
            verify(inside > 100, "the disc has pixels");
            compare(insideChanged, 0, "pixels of the Moon's disc changed with the night sky");
            verify(ringChanged > ring / 2, "the sky around the Moon changes with the night sky");
        }

        // --- (c) The lunar eclipse on the view's Moon ---------------------------------------

        // The Moon's disc pixels (centre at least 1.5 px inside the limb) of a grab: mean linear
        // R, G, B and luminance.
        function moonMeans(image, moon) {
            const c = moon.centre, r = moon.radiusPx - 1.5;
            let n = 0, R = 0, G = 0, B = 0, L = 0;
            for (let y = Math.floor(c.y - r); y <= Math.ceil(c.y + r); ++y)
                for (let x = Math.floor(c.x - r); x <= Math.ceil(c.x + r); ++x)
                    if (Math.hypot(x + 0.5 - c.x, y + 0.5 - c.y) <= r) {
                        ++n;
                        R += lin(image.red(x, y));
                        G += lin(image.green(x, y));
                        B += lin(image.blue(x, y));
                        L += luminance(image, x, y);
                    }
            return { n: n, r: R / n, g: G / n, b: B / n, l: L / n };
        }

        // Grabs with the lunar eclipse input on and off: { on, off, moon, outsideChanged }.
        function eclipsePair(view, t, tag) {
            const W = view.width, H = view.height;
            const on = grab(view, tag + "-on");
            view.lunarEclipse = false;
            frames(view);
            const off = grab(view, tag + "-off");
            view.lunarEclipse = true;
            const moon = SkyBodies.skyMoon({ camera: view.cameraParams, width: W, height: H, timeMs: t, sunDirection: sunAt(t) });
            const rect = moon.rect;
            let outsideChanged = 0, changed = 0;
            for (let y = 0; y < H; ++y)
                for (let x = 0; x < W; ++x)
                    if (!same(on, off, x, y)) {
                        ++changed;
                        if (x < rect.x || x >= rect.x + rect.width || y < rect.y || y >= rect.y + rect.height)
                            ++outsideChanged;
                    }
            return { on: on, off: off, moon: moon, changed: changed, outsideChanged: outsideChanged };
        }

        function test_lunarEclipseOnTheViewsMoon_data() {
            return assertionSizes.map(o => ({ tag: o.name, size: o }));
        }

        function test_lunarEclipseOnTheViewsMoon(data) {
            const view = create({ time: eclipse, skyMoonMap: fixture("moon-grey.png") }, data.size);
            const p = eclipsePair(view, eclipse, "eclipse-" + data.tag);
            const a = moonMeans(p.on, p.moon), b = moonMeans(p.off, p.moon);
            const ratio = a.l / b.l;
            console.log("earthmoon (c) " + data.tag + ": disc of " + a.n + " px, mean luminance in eclipse " + a.l.toExponential(3)
                + " vs " + b.l.toExponential(3) + " (ratio " + ratio.toFixed(4) + "); linear R, G, B in eclipse " + a.r.toExponential(3)
                + ", " + a.g.toExponential(3) + ", " + a.b.toExponential(3) + "; pixels changed " + p.changed + ", outside the Moon's rect "
                + p.outsideChanged);
            verify(ratio <= totalityRatioBound, "the eclipsed disc is not dark enough: " + ratio);
            verify(a.r > a.g && a.g > a.b, "the eclipsed disc is not reddish");
            compare(p.outsideChanged, 0, "pixels outside the Moon changed");
            // A full Moon without an eclipse: the term changes nothing.
            const full = create({ time: fullMoon, skyMoonMap: fixture("moon-grey.png") }, data.size);
            const q = eclipsePair(full, fullMoon, "full-moon-" + data.tag);
            console.log("earthmoon (c) " + data.tag + " full Moon 2025-04-13: pixels changed " + q.changed);
            compare(q.changed, 0, "the eclipse input changed the picture outside an eclipse");
        }

        // --- (d) The lunar eclipse on the night sky's Moon ------------------------------------

        function test_lunarEclipseOnTheSkyMoon() {
            // A camera 6 Earth radii above the sub-lunar point looking away from the Earth (pitch
            // 180°) with a 3° field of view, inside the totality of 2025-03-14.
            const t = Date.parse("2025-03-14T07:05:00Z");
            const m = Astronomy.moonFromEarth(t), fov = 3, size = assertionSizes[0];
            const props = { time: t, view: "wholeEarth", nightSky: true, milkyWayMap: fixture("milkyway-black.ktx"),
                skyMoonMap: fixture("moon-grey.png"), lat: m.lat, lon: m.lon, zoom: Math.tan(Math.asin(1 / 6)) / Math.tan(fov / 2 * deg),
                pitch: 180, heading: 0, tilt: 0, fov: fov, shiftX: 0.071, shiftY: 0.053 };
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            frameSpy.target = root.Window.window;
            const initial = Object.assign({ z: ++zTop, width: size.width, height: size.height, motion: "fixed", timeScale: 0,
                cloudMode: "off" }, props);
            initial.clockStart = t;
            delete initial.time;
            const view = createTemporaryObject(component, root, initial);
            tryVerify(() => view.texturesReady && findChild(view, "nightSky") !== null && findChild(view, "nightSky").ready
                && findChild(view, "skyBodies").moonDrawn, 60000, "the night sky's Moon is not drawn");
            const p = eclipsePair(view, t, "sky-moon-eclipse");
            const a = moonMeans(p.on, p.moon), b = moonMeans(p.off, p.moon);
            console.log("earthmoon (d): sky Moon " + fmt(2 * p.moon.radiusPx) + " px across, mean luminance in eclipse "
                + a.l.toExponential(3) + " vs " + b.l.toExponential(3) + " (ratio " + (a.l / b.l).toFixed(4) + "); linear R, G, B "
                + a.r.toExponential(3) + ", " + a.g.toExponential(3) + ", " + a.b.toExponential(3) + "; pixels outside its rect changed "
                + p.outsideChanged);
            verify(a.l / b.l <= totalityRatioBound, "the eclipsed sky Moon is not dark enough");
            verify(a.r > a.g && a.g > a.b, "the eclipsed sky Moon is not reddish");
            compare(p.outsideChanged, 0, "pixels outside the sky Moon changed");
        }

        // --- (e) The view's Moon map only in the body sampler ------------------------------------

        function test_moonMapOnlyInTheBodySampler_data() {
            return assertionSizes.map(o => ({ tag: o.name, size: o }));
        }

        // The view's Moon binds its map to the body sampler of shaders/body.frag and an Image without
        // a source to the ring sampler (Qt's dummy texture), never the map to both.
        function test_moonMapOnlyInTheBodySampler(data) {
            const view = create({ time: gibbous }, data.size);
            const moon = findChild(view, "viewMoon");
            verify(moon.bodyMap === findChild(view, "viewMoonImage"), "the body sampler reads the view's Moon map");
            compare(moon.bodyMap.status, Image.Ready, "the Moon map is loaded");
            verify(moon.ringMap !== moon.bodyMap, "the ring sampler reads the Moon map");
            const ring = findChild(view, "viewMoonRingImage");
            verify(ring !== null, "the view's Moon has a ring Image");
            verify(moon.ringMap === ring, "the ring sampler reads the view's Moon's ring Image");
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
            return assertionSizes.map(o => ({ tag: o.name, size: o }));
        }

        // The view's Moon draws its map (the shipped one: 1024×512 minified to a disc of about 32 px
        // in radius) with its own filtering also after a ShaderEffect with shaders/body.frag read the
        // same map unfiltered in its ring sampler: the same view grabs the same picture before and
        // after two frames of that effect. (Qt Quick shares one texture per loaded map, and OpenGL
        // keeps the sampling with the texture.)
        function test_moonMapFilteringAfterAnotherUse(data) {
            const view = create({ time: gibbous }, data.size);
            const before = grab(view);
            view.visible = false;
            const effect = createTemporaryObject(unfilteredRingEffect, root, { width: 64, height: 64,
                other: fixture("moon-grey.png"), source: view.skyMoonMap });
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
            console.log("earthmoon (e) " + data.tag + ": Moon map filtering after another use: " + differing + " pixels differ, max "
                + maxDiff);
            compare(differing, 0, "the view drew the Moon map with another filtering");
        }

        // --- References ---------------------------------------------------------------------

        function test_reference_data() {
            const rows = [];
            for (const c of [{ name: "gibbous", time: gibbous }, { name: "lunar-eclipse", time: eclipse }])
                for (const o of referenceSizes)
                    rows.push({ tag: c.name + "-" + o.name, time: c.time, size: o });
            return rows;
        }

        function test_reference(data) {
            const view = create({ time: data.time, cloudMode: "bundled", nightSky: true }, data.size);
            const moon = findChild(view, "viewMoon");
            // One Moon: the night sky's is not drawn in this view and its map not loaded.
            verify(!findChild(view, "skyMoon").visible, "the night sky's Moon is drawn too");
            compare(findChild(view, "skyMoonImage").source.toString(), "", "the night sky's Moon map is loaded");
            const image = grab(view);
            console.log("earthmoon reference " + data.tag + ": camera " + JSON.stringify(view.cameraParams) + "; Moon rect "
                + JSON.stringify({ x: moon.x, y: moon.y, width: moon.width, height: moon.height }));
            image.save(localPath("../../build/render/earth-moon-" + data.tag + ".png"));
        }

        function localPath(relative) {
            const url = Qt.resolvedUrl(relative).toString();
            return decodeURIComponent(url.replace(/^file:\/\//, ""));
        }
    }
}
