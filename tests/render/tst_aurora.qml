// SPDX-License-Identifier: MIT
// Headless render test of the auroras in the assembled EarthView (build/package) at 4K: frames of
// 3840×2160 and 2160×3840, motion "fixed", the clock frozen at 2026-12-22 01:30 UTC, the shipped
// maps, clouds, night sky, solar eclipse and the Sun's live image off unless a case sets them. Every
// view points its forecast URL at 127.0.0.1:9 (refused), so no case reaches NOAA; the grids are local
// pictures (auroraGridImage) that tools/render-test.sh writes with tests/render/aurora-fixtures.mjs:
// aurora-k0.bmp (every cell 0 %) and aurora-k7.bmp (upstream's synthOvation(7): the oval at the
// geomagnetic colatitude 31.9°, 3.34° wide, peak 100 %), with their cap bounds in aurora-fixtures.mjs.
// One view per case and orientation walks the states off (auroras false), empty (the k0 grid), none
// (auroras on, no grid) and strong (the k7 grid). Cases:
// - off identity: empty and none give the same picture as off, every pixel, with the term's uniform
//   off (whole-Earth night, Horizon night, a day view, whole-Earth night with clouds);
// - the strong grid: every changed pixel's shell point (r = 1.010, the pixel centre's ray) lies on the
//   night side and inside the cap, within one pixel's footprint; the night views light the projected
//   oval; Horizon night lights antialiased limb pixels and glow-only pixels;
// - after the composite: the increment of the strong grid is the same over the clouds and without;
// - no seam at magnetic longitude ±180° and none at geographic longitude 0°/360° (Horizon night);
// - the Earth & Moon view draws the same term inside the globe's item; Mars and the Sun draw nothing;
// - reference grabs: the whole-Earth night case with the strong grid at 320×180 and 180×320, saved as
//   build/render/aurora-whole-earth-night-<orientation>.png for tools/render-test.sh to compare.
// The 4K grabs of the whole-Earth and Horizon night cases with the strong grid go to
// build/render/aurora-4k/, which tools/render-test.sh does not compare with references. The window
// needs an X screen of at least 3840×3840 (tools/render-test.sh).
import QtQuick
import QtTest
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/astronomy.mjs" as Astronomy
import "../../build/package/contents/ui/aurora.mjs" as Aurora
import "../../build/render/fixtures/aurora-fixtures.mjs" as Grids

Item {
    id: root

    width: 3840
    height: 3840

    TestCase {
        name: "Aurora"
        when: windowShown

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        readonly property real t0: Date.UTC(2026, 11, 22, 1, 30)
        readonly property string auroraUrl: "http://127.0.0.1:9/aurora-render/json/ovation_aurora_latest.json"
        readonly property var sizes: [{ name: "landscape", w: 3840, h: 2160 }, { name: "portrait", w: 2160, h: 3840 }]
        // The views. The cameras stand over the place, so the frame centre is the place and the ovals
        // lie off it. Horizon night stands at Madrid, not Prague: from Prague the portrait frame shows
        // no lit limb pixel and neither seam meridian, while from Madrid both orientations show the lit
        // oval at the limb and both seam meridians crossing it, 200 px apart and 470 px (magnetic) and
        // 270 px (geographic) right of the frame centre in landscape.
        readonly property var places: ({
                wholeNight: { view: "wholeEarth", lat: 52, lon: -75 },
                horizonNight: { view: "horizon", lat: 40.42, lon: -3.70 },
                day: { view: "wholeEarth", lat: -20, lon: 155 }
            })
        readonly property real shellRadius: 1.010
        // The k7 oval: upstream's synthOvation(7) colatitude and width, radians.
        readonly property real ovalColat: (20 + 1.7 * 7) * Math.PI / 180
        readonly property real ovalWidth: (1.8 + 0.22 * 7) * Math.PI / 180
        // A pixel is changed when a channel differs by more than this.
        readonly property int changeLevel: 2
        // Sampling stride of the strong-grid checks, pixels.
        readonly property int stride: 4
        // Smallest number of sampled changed pixels inside the projected oval in the night views, half
        // the smallest count measured on llvmpipe: whole-Earth night 6196 in both orientations (6174
        // with clouds), Horizon night 37485 landscape and 25636 portrait.
        readonly property var ovalMin: ({ wholeNight: 3087, horizonNight: 12818 })
        // Smallest number of sampled changed pixels in the Earth & Moon view, half the count measured
        // on llvmpipe: 55 landscape, 15 portrait.
        readonly property var earthMoonMin: ({ landscape: 27, portrait: 7 })

        function localPath(relative) {
            return decodeURIComponent(Qt.resolvedUrl(relative).toString().replace(/^file:\/\//, ""));
        }

        function fixture(name) {
            return Qt.resolvedUrl("../../build/render/fixtures/" + name).toString();
        }

        function create(place, size, extra) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            frameSpy.target = root.Window.window;
            const initial = Object.assign({
                width: size.w, height: size.h, view: place.view, lat: place.lat, lon: place.lon,
                motion: "fixed", timeScale: 0, clockStart: t0, cloudMode: "off", nightSky: false,
                solarEclipse: false, sunLiveImage: false, auroraUrl: auroraUrl
            }, extra || {});
            const view = createTemporaryObject(component, root, initial);
            verify(view, "EarthView could not be instantiated");
            const clouds = findChild(view, "cloudLayer");
            tryVerify(() => view.ready && (view.cloudMode === "off" || view.body !== "earth"
                || (clouds.front.status === Image.Ready && clouds.front.source.toString() === view.bundledCloudMap.toString())),
                60000, "the view did not become ready");
            const effect = findChild(view, "earthEffect");
            verify(effect.status !== ShaderEffect.Error, "shader error: " + effect.log);
            if (view.view === "earthMoon")
                tryVerify(() => findChild(view, "viewMoon").visible, 30000, "the view's Moon is not drawn");
            return view;
        }

        // Two scheduler updates, each waited for until its frame is swapped, then the grab.
        function draw(view) {
            for (let i = 0; i < 2; ++i) {
                frameSpy.clear();
                view.boost(0);
                frameSpy.wait(60000);
            }
            const image = grabImage(view);
            compare(image.width, view.width);
            compare(image.height, view.height);
            return image;
        }

        // Puts the view into a grid state and grabs it: "off" (auroras false), "none" (auroras on, no
        // grid), "empty" (the k0 grid) or "strong" (the k7 grid), committed by the view's updates.
        function setGrid(view, state) {
            const layer = findChild(view, "auroraLayer");
            if (state === "off" || state === "none") {
                view.auroras = state === "none";
                view.auroraGridImage = "";
                tryVerify(() => !view.auroraGridShown, 10000, state + ": the grid is released");
            } else {
                const source = fixture(state === "empty" ? "aurora-k0.bmp" : "aurora-k7.bmp");
                view.auroras = true;
                view.auroraGridImage = source;
                tryVerify(() => view.auroraGridShown && String(view.auroraGridSource) === source && layer.front.status === Image.Ready,
                    10000, state + ": the grid is committed");
            }
            return draw(view);
        }

        // Pixels differing between two grabs of the same size: { count, first } (every pixel).
        function differing(a, b) {
            let count = 0, first = null;
            for (let y = 0; y < a.height; ++y)
                for (let x = 0; x < a.width; ++x)
                    if (a.red(x, y) !== b.red(x, y) || a.green(x, y) !== b.green(x, y) || a.blue(x, y) !== b.blue(x, y)) {
                        if (first === null)
                            first = [x, y];
                        ++count;
                    }
            return { count: count, first: first };
        }

        function compareImages(a, b, label) {
            if (a.equals(b))
                return;
            const d = differing(a, b);
            fail(label + ": " + d.count + " pixels differ, the first at " + JSON.stringify(d.first));
        }

        function changed(a, b, x, y) {
            return Math.abs(a.red(x, y) - b.red(x, y)) > changeLevel || Math.abs(a.green(x, y) - b.green(x, y)) > changeLevel
                || Math.abs(a.blue(x, y) - b.blue(x, y)) > changeLevel;
        }

        function luminance(img, x, y) {
            return 0.2126 * img.red(x, y) + 0.7152 * img.green(x, y) + 0.0722 * img.blue(x, y);
        }

        function dot(a, b) {
            return a.x * b.x + a.y * b.y + a.z * b.z;
        }

        function cross(a, b) {
            return { x: a.y * b.z - a.z * b.y, y: a.z * b.x - a.x * b.z, z: a.x * b.y - a.y * b.x };
        }

        function normalize(a) {
            const l = Math.hypot(a.x, a.y, a.z);
            return { x: a.x / l, y: a.y / l, z: a.z / l };
        }

        function smoothstep(e0, e1, x) {
            const t = Math.max(0, Math.min(1, (x - e0) / (e1 - e0)));
            return t * t * (3 - 2 * t);
        }

        // The view's geometry as earth.frag sees it: camera, frame, Sun, poles, cap.
        function geometry(view) {
            const params = view.cameraParams;
            return {
                params: params, width: view.width, height: view.height,
                basis: Camera.cameraBasis(params), frame: Camera.frameGeometry(params, view.width, view.height),
                sun: view.sunDirection, poleN: Aurora.POLE_N_VEC, poleS: Aurora.POLE_S_VEC
            };
        }

        // The ray of the centre of pixel (x, y) as earth.frag computes it: { d, qLen, tca, m }.
        function rayAt(g, x, y) {
            const a = (x + 0.5 - g.frame.centerX) / g.frame.focal, b = -(y + 0.5 - g.frame.centerY) / g.frame.focal;
            const f = g.basis.forward, r = g.basis.right, u = g.basis.up, p = g.basis.position;
            const q = { x: f.x + a * r.x + b * u.x, y: f.y + a * r.y + b * u.y, z: f.z + a * r.z + b * u.z };
            const qLen = Math.hypot(q.x, q.y, q.z);
            const d = { x: q.x / qLen, y: q.y / qLen, z: q.z / qLen };
            const tca = -dot(p, d);
            const m = Math.sqrt(Math.max(dot(p, p) - tca * tca, 0));
            return { d: d, qLen: qLen, tca: tca, m: m };
        }

        // The unit point of the aurora shell the pixel's ray meets first, or null.
        function shellPoint(g, x, y) {
            const ray = rayAt(g, x, y), p = g.basis.position, R = shellRadius;
            if (ray.tca <= 0 || ray.m >= R || dot(p, p) <= R * R)
                return null;
            const t = ray.tca - Math.sqrt(R * R - ray.m * ray.m);
            return { x: (p.x + t * ray.d.x) / R, y: (p.y + t * ray.d.y) / R, z: (p.z + t * ray.d.z) / R };
        }

        // earth.frag's limb coverage of the pixel.
        function coverageAt(g, x, y) {
            const ray = rayAt(g, x, y);
            const pixelAngle = 1 / g.frame.focal / ray.qLen;
            return ray.tca > 0 ? Math.max(0, Math.min(1, 0.5 + (1 - ray.m) / (pixelAngle * ray.tca))) : 0;
        }

        // The shell points of the pixel and of its four neighbours: the pixel's footprint.
        function footprint(g, x, y) {
            const points = [];
            for (const o of [[0, 0], [-1, 0], [1, 0], [0, -1], [0, 1]]) {
                const P = shellPoint(g, x + o[0], y + o[1]);
                if (P !== null)
                    points.push(P);
            }
            return points;
        }

        function nearPole(g, P) {
            return Math.max(dot(P, g.poleN), dot(P, g.poleS));
        }

        // The changed pixels of strong against off, sampled every stride pixels, classified by their
        // shell points. With limb, every pixel near the limb (rays within 0.99 … 1.010 of the centre)
        // is checked too: { sampled, outsideShell, daySide, outsideCap, inOval, limb, glowOnly,
        // outsideRect, maxSun, maxColat }.
        function classify(g, off, strong, capCos, rect, limb) {
            const s = { sampled: 0, outsideShell: 0, daySide: 0, outsideCap: 0, inOval: 0, limb: 0, glowOnly: 0, outsideRect: 0,
                maxSun: -2, maxColat: 0 };
            const visit = (x, y, counted) => {
                if (!changed(off, strong, x, y))
                    return;
                if (counted)
                    ++s.sampled;
                if (rect && (x < rect.x || x >= rect.x + rect.width || y < rect.y || y >= rect.y + rect.height))
                    ++s.outsideRect;
                const points = footprint(g, x, y);
                if (points.length === 0) {
                    ++s.outsideShell;
                    return;
                }
                if (points.every(P => dot(P, g.sun) >= 0.06))
                    ++s.daySide;
                if (points.every(P => nearPole(g, P) < capCos))
                    ++s.outsideCap;
                const P = shellPoint(g, x, y);
                if (P !== null) {
                    s.maxSun = Math.max(s.maxSun, dot(P, g.sun));
                    s.maxColat = Math.max(s.maxColat, Math.acos(Math.min(1, nearPole(g, P))));
                    const c = Math.acos(Math.min(1, nearPole(g, P)));
                    if (counted && Math.abs(c - ovalColat) <= ovalWidth && 1 - smoothstep(-0.24, 0.06, dot(P, g.sun)) >= 0.5)
                        ++s.inOval;
                }
                if (!counted) {
                    const coverage = coverageAt(g, x, y);
                    if (coverage > 0 && coverage < 1)
                        ++s.limb;
                    else if (coverage <= 0)
                        ++s.glowOnly;
                }
            };
            for (let y = 0; y < g.height; y += stride)
                for (let x = 0; x < g.width; x += stride) {
                    visit(x, y, true);
                    if (!limb)
                        continue;
                    const m = rayAt(g, x, y).m;
                    if (m > 0.99 && m < shellRadius + 0.002)
                        for (let dy = 0; dy < stride; ++dy)
                            for (let dx = 0; dx < stride; ++dx)
                                if (x + dx < g.width && y + dy < g.height && rayAt(g, x + dx, y + dy).m > 0.99)
                                    visit(x + dx, y + dy, false);
                }
            return s;
        }

        function caseRows(cases) {
            const rows = [];
            for (const c of cases)
                for (const size of sizes)
                    rows.push({ tag: c.name + "-" + size.name, c: c, size: size });
            return rows;
        }

        readonly property var identityCases: [
            { name: "whole-earth-night", place: "wholeNight" },
            { name: "horizon-night", place: "horizonNight" },
            { name: "day", place: "day" },
            { name: "whole-earth-night-clouds", place: "wholeNight", extra: { cloudMode: "bundled" } }
        ]

        // --- No grid, an empty grid and the auroras off draw the same picture -------------------

        function test_offIdentity_data() {
            return caseRows(identityCases);
        }

        function test_offIdentity(data) {
            const view = create(places[data.c.place], data.size, data.c.extra);
            const effect = findChild(view, "earthEffect");
            const off = setGrid(view, "off");
            compare(effect.auroraOn, 0, data.tag + ": off");
            const empty = setGrid(view, "empty");
            compare(effect.auroraOn, 0, data.tag + ": empty");
            compare(view.auroraCapBound, -2, data.tag + ": the empty grid has no cell of at least 4 %");
            compareImages(empty, off, data.tag + ": the empty grid against off");
            const none = setGrid(view, "none");
            compare(effect.auroraOn, 0, data.tag + ": none");
            compareImages(none, off, data.tag + ": no grid against off");
        }

        // --- The strong grid -----------------------------------------------------------------

        function test_strongGrid_data() {
            return caseRows(identityCases);
        }

        // The night side and the cap need no slack beyond the pixel's footprint: the shader exits at
        // the pixel centre's shell point, which classify computes the same way.
        function test_strongGrid(data) {
            const view = create(places[data.c.place], data.size, data.c.extra);
            const effect = findChild(view, "earthEffect");
            const off = setGrid(view, "off");
            const strong = setGrid(view, "strong");
            compare(effect.auroraOn, 1, data.tag + ": the term is on");
            compare(view.auroraCapBound, Grids.K7_CAP_COS, data.tag + ": the k7 grid's cap bound");
            compare(effect.auroraCapCos, Grids.K7_CAP_COS, data.tag + ": the shader's cap");
            if (data.c.name === "whole-earth-night" || data.c.name === "horizon-night")
                strong.save(localPath("../../build/render/aurora-4k/" + data.tag + ".png"));
            const g = geometry(view);
            const s = classify(g, off, strong, Grids.K7_CAP_COS, null, data.c.place === "horizonNight");
            console.log(data.tag + ": " + JSON.stringify(s));
            compare(s.outsideShell, 0, data.tag + ": changed pixels whose rays miss the shell");
            compare(s.daySide, 0, data.tag + ": changed pixels on the day side");
            compare(s.outsideCap, 0, data.tag + ": changed pixels outside the cap");
            if (ovalMin[data.c.place] !== undefined)
                verify(s.inOval >= ovalMin[data.c.place], data.tag + ": changed pixels in the oval: " + s.inOval);
            if (data.c.place === "horizonNight") {
                verify(s.limb >= 1, data.tag + ": antialiased limb pixels lit: " + s.limb);
                verify(s.glowOnly >= 1, data.tag + ": glow-only pixels lit: " + s.glowOnly);
            }
        }

        // --- The term is added after the composite ---------------------------------------------

        function test_afterComposite_data() {
            return caseRows([{ name: "whole-earth-night", place: "wholeNight" }]);
        }

        function test_afterComposite(data) {
            const increments = [];
            for (const extra of [{ cloudMode: "bundled", bundledCloudMap: fixture("clouds-full.png") }, { cloudMode: "off" }]) {
                const view = create(places.wholeNight, data.size, extra);
                const off = setGrid(view, "off");
                const strong = setGrid(view, "strong");
                increments.push({ off: off, strong: strong });
                view.destroy();
                wait(0);
            }
            const clouds = increments[0], clear = increments[1];
            let compared = 0, worst = 0, at = null;
            for (let y = 0; y < data.size.h; y += stride)
                for (let x = 0; x < data.size.w; x += stride) {
                    const pairs = [clouds, clear];
                    if (!pairs.every(p => Math.max(p.strong.red(x, y), p.strong.green(x, y), p.strong.blue(x, y)) < 250
                        && p.strong.green(x, y) - p.off.green(x, y) >= 3))
                        continue;
                    ++compared;
                    for (const ch of ["red", "green", "blue"]) {
                        const a = clouds.strong[ch](x, y) - clouds.off[ch](x, y), b = clear.strong[ch](x, y) - clear.off[ch](x, y);
                        if (Math.abs(a - b) > worst) {
                            worst = Math.abs(a - b);
                            at = [x, y, ch, a, b];
                        }
                    }
                }
            console.log(data.tag + ": " + compared + " sampled pixels compared, largest increment difference " + worst + " " + JSON.stringify(at));
            verify(compared >= 100, data.tag + ": pixels lit by the auroras below saturation in both: " + compared);
            verify(worst <= 1, data.tag + ": the increment over the clouds differs from the one without: " + JSON.stringify(at));
        }

        // --- Seams ------------------------------------------------------------------------------

        // The magnetic frame of earth.frag around pole: q1, q2.
        function magneticFrame(pole) {
            const q1 = normalize(cross(pole, Math.abs(pole.y) < 0.99 ? { x: 0, y: 1, z: 0 } : { x: 1, y: 0, z: 0 }));
            return { q1: q1, q2: cross(pole, q1) };
        }

        // The unit point at geomagnetic colatitude c and magnetic longitude phi (radians) around pole.
        function magneticPoint(pole, c, phi) {
            const f = magneticFrame(pole), s = Math.sin(c), co = Math.cos(c), cp = Math.cos(phi), sp = Math.sin(phi);
            return {
                x: co * pole.x + s * (cp * f.q1.x + sp * f.q2.x),
                y: co * pole.y + s * (cp * f.q1.y + sp * f.q2.y),
                z: co * pole.z + s * (cp * f.q1.z + sp * f.q2.z)
            };
        }

        // The screen position of a unit point lifted to the aurora shell, or null where the shell's
        // front face there is not seen inside the frame (4 px margin).
        function projectShell(g, P) {
            const X = { x: P.x * shellRadius, y: P.y * shellRadius, z: P.z * shellRadius };
            const p = g.basis.position;
            if (dot({ x: X.x - p.x, y: X.y - p.y, z: X.z - p.z }, X) >= 0)
                return null;
            const s = Camera.projectToScreen(X, g.params, g.width, g.height);
            if (!s.inFront || s.x < 4 || s.x > g.width - 4 || s.y < 4 || s.y > g.height - 4)
                return null;
            return s;
        }

        // The auroras' luminance increment (strong − off) at item point (x, y), bilinear between
        // pixel centres.
        function increment(off, strong, x, y) {
            const fx = x - 0.5, fy = y - 0.5, x0 = Math.floor(fx), y0 = Math.floor(fy), u = fx - x0, v = fy - y0;
            const inc = (i, j) => luminance(strong, i, j) - luminance(off, i, j);
            return (1 - v) * ((1 - u) * inc(x0, y0) + u * inc(x0 + 1, y0)) + v * ((1 - u) * inc(x0, y0 + 1) + u * inc(x0 + 1, y0 + 1));
        }

        // The mean contrast across a line on the shell: point(t, a) is the unit point at t along the
        // line and a radians across it. At each t of ts on the dark night side (dark = 1) the pair of
        // shell points straddling the line at the same t, 2 px to either side of it on screen, is
        // compared: |increment(left) − increment(right)|. Straddling along the shell's own coordinate
        // (magnetic longitude, longitude) keeps the pair on one parallel, also where the shell is seen
        // obliquely. Only pairs with an increment of at least 1 level count. { mean, count }.
        function seamContrast(g, off, strong, point, ts) {
            const e = 1e-4;
            let sum = 0, count = 0;
            for (const t of ts) {
                if (1 - smoothstep(-0.24, 0.06, dot(point(t, 0), g.sun)) < 1)
                    continue;
                const s0 = projectShell(g, point(t, -e)), s1 = projectShell(g, point(t, e));
                if (s0 === null || s1 === null)
                    continue;
                const across = 2 / (Math.hypot(s1.x - s0.x, s1.y - s0.y) / (2 * e));
                const a = projectShell(g, point(t, -across)), b = projectShell(g, point(t, across));
                if (a === null || b === null)
                    continue;
                const ia = increment(off, strong, a.x, a.y), ib = increment(off, strong, b.x, b.y);
                if (Math.max(ia, ib) < 1)
                    continue;
                sum += Math.abs(ia - ib);
                ++count;
            }
            return { mean: count > 0 ? sum / count : NaN, count: count };
        }

        // The seam rule of tests/render/tst_earthview.qml test_seam, with a floor of 1 level instead of
        // 4: the contrast across the seam is at most twice the largest contrast across the control
        // lines, or 1 level (the rounding of the pair to 8 bits). The increment of a synthetic grid
        // carries no texture detail; with a floor of 4 the geographic test passes a grid lookup without
        // the repeated column 360, whose step at 0° measures 1.4 levels (docs/renderer.md "Render
        // tests").
        function checkSeam(label, seam, controls) {
            verify(seam.count >= 100, label + ": only " + seam.count + " lit points on the seam");
            let control = 0;
            for (const c of controls) {
                verify(c.count >= 100, label + ": only " + c.count + " lit points on a control line");
                control = Math.max(control, c.mean);
            }
            console.log(label + ": seam contrast " + seam.mean.toFixed(2) + " (" + seam.count + " points), largest control "
                + control.toFixed(2) + ", limit " + Math.max(2 * control, 1).toFixed(2));
            verify(seam.mean <= Math.max(2 * control, 1), label + ": seam contrast " + seam.mean + " vs control " + control);
        }

        function seamGrabs(size) {
            const view = create(places.horizonNight, size);
            const off = setGrid(view, "off");
            const strong = setGrid(view, "strong");
            return { view: view, g: geometry(view), off: off, strong: strong };
        }

        function test_seamMagnetic_data() {
            return caseRows([{ name: "seam-magnetic", place: "horizonNight" }]);
        }

        // Magnetic longitude ±180° of the north oval against ±170° and ±175°, at geomagnetic
        // colatitudes across the k7 oval (31.9° ± 1.5 · 3.34°, every 0.01°).
        function test_seamMagnetic(data) {
            const r = seamGrabs(data.size);
            const DEG = Math.PI / 180, cs = [];
            for (let c = ovalColat - 1.5 * ovalWidth; c <= ovalColat + 1.5 * ovalWidth; c += 0.01 * DEG)
                cs.push(c);
            const line = phi => (c, a) => magneticPoint(r.g.poleN, c, phi + a);
            checkSeam(data.tag, seamContrast(r.g, r.off, r.strong, line(Math.PI), cs),
                [-175, -170, 170, 175].map(phi => seamContrast(r.g, r.off, r.strong, line(phi * DEG), cs)));
        }

        function test_seamGeographic_data() {
            return caseRows([{ name: "seam-geographic", place: "horizonNight" }]);
        }

        // Longitude 0°/360° against ±5° and ±10°, at latitudes 40° … 80° N every 0.01°, where the k7
        // oval crosses them.
        function test_seamGeographic(data) {
            const r = seamGrabs(data.size);
            const lats = [];
            for (let lat = 40; lat <= 80; lat += 0.01)
                lats.push(lat);
            const line = lon => (lat, a) => Astronomy.latLonToVec(lat, lon + a * 180 / Math.PI);
            checkSeam(data.tag, seamContrast(r.g, r.off, r.strong, line(0), lats),
                [-10, -5, 5, 10].map(lon => seamContrast(r.g, r.off, r.strong, line(lon), lats)));
        }

        // --- The Earth & Moon view -------------------------------------------------------------

        function test_earthMoon_data() {
            return caseRows([{ name: "earth-moon", place: "wholeNight" }]);
        }

        function test_earthMoon(data) {
            const view = create(places.wholeNight, data.size, { view: "earthMoon" });
            const effect = findChild(view, "earthEffect");
            const off = setGrid(view, "off");
            const strong = setGrid(view, "strong");
            compare(effect.auroraOn, 1, data.tag + ": the term is on");
            const rect = { x: effect.x, y: effect.y, width: effect.width, height: effect.height };
            const s = classify(geometry(view), off, strong, Grids.K7_CAP_COS, rect, false);
            console.log(data.tag + ": globe item " + JSON.stringify(rect) + ", " + JSON.stringify(s));
            verify(s.sampled >= earthMoonMin[data.size.name], data.tag + ": changed pixels: " + s.sampled);
            compare(s.outsideRect, 0, data.tag + ": changed pixels outside the globe's item");
            compare(s.outsideShell, 0, data.tag + ": changed pixels whose rays miss the shell");
            compare(s.daySide, 0, data.tag + ": changed pixels on the day side");
            compare(s.outsideCap, 0, data.tag + ": changed pixels outside the cap");

            // The same uniforms as the whole-Earth view with the same grid.
            const whole = create(places.wholeNight, { w: 320, h: 180 });
            setGrid(whole, "strong");
            const wholeEffect = findChild(whole, "earthEffect");
            for (const name of ["auroraOn", "auroraCapCos", "auroraTime"])
                compare(effect[name], wholeEffect[name], data.tag + ": " + name);
        }

        // --- Other bodies and the Sun ----------------------------------------------------------

        function test_otherBodies_data() {
            const rows = [];
            for (const body of ["mars", "sun"])
                for (const size of sizes)
                    rows.push({ tag: body + "-" + size.name, body: body, size: size });
            return rows;
        }

        function test_otherBodies(data) {
            const view = create(places.wholeNight, data.size, { body: data.body, auroras: true, auroraGridImage: fixture("aurora-k7.bmp") });
            const with_ = draw(view);
            wait(300);
            const effect = findChild(view, "earthEffect");
            compare(effect.visible, false, data.tag + ": the globe's effect is hidden");
            compare(effect.auroraOn, 0, data.tag + ": the term is off");
            compare(view.auroraGridShown, false, data.tag + ": no grid is held");
            view.auroras = false;
            const without = draw(view);
            compareImages(with_, without, data.tag + ": the auroras on against off");
        }

        // --- Reference grabs ---------------------------------------------------------------------

        function test_reference_data() {
            return [
                { tag: "aurora-whole-earth-night-landscape", size: { w: 320, h: 180 } },
                { tag: "aurora-whole-earth-night-portrait", size: { w: 180, h: 320 } }
            ];
        }

        function test_reference(data) {
            const view = create(places.wholeNight, data.size);
            const image = setGrid(view, "strong");
            compare(findChild(view, "earthEffect").auroraOn, 1, data.tag + ": the term is on");
            image.save(localPath("../../build/render/" + data.tag + ".png"));
        }
    }
}
