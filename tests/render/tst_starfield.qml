// SPDX-License-Identifier: MIT
// Headless pixel assertions of the night sky's star field (the assembled EarthView, build/package,
// see tools/build.sh) in a 960×540 landscape and a 540×960 portrait frame, with the real textures,
// cloud mode "off", motion "fixed" and a frozen clock. The star catalogue comes from the shipped
// star table, decoded by tools/render-test.sh into build/render/fixtures/stars.mjs. Each scenario
// compares the view with the night sky off and on, or measures stars against their catalogue
// places:
// (a) the Earth's disc unchanged by the stars, and no pixel darkened;
// (b) a star added onto the atmosphere glow next to the lit limb;
// (c) a setting star fading continuously across the dark limb;
// (d) the camera inside the atmosphere shell: no ground pixel changed, stars above the horizon;
// (e) a star's summed brightness constant over sub-pixel sky rotations;
// (f) the star image: sigma at least 0.7 px, size and flux scaling with the device pixel ratio;
// (g) stars at their true directions, precessed to the date;
// (h) brightness following upstream's exposure rule from the day to the night side;
// (i) colour from the colour index;
// (j) nothing of the night sky loaded with the night sky off.
// Every view shows the black Milky Way map (build/render/fixtures/milkyway-black.ktx, written by
// tools/render-test.sh), which adds nothing, so the stars are measured alone.
// Every measured value is logged. See docs/renderer.md "Night sky" and docs/development.md.
import QtQuick
import QtTest
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/astronomy.mjs" as Astronomy
import "../../build/package/contents/ui/sky.mjs" as Sky
import "../../build/render/fixtures/stars.mjs" as Stars

// TestCase itself is invisible, so the views under test are parented to this visible root,
// which is large enough for both orientations.
Item {
    id: root

    width: 960
    height: 960

    TestCase {
        id: testCase

        name: "StarField"
        when: windowShown

        readonly property var orientations: [
            { name: "landscape", width: 960, height: 540 },
            { name: "portrait", width: 540, height: 960 }
        ]
        readonly property var landscape: orientations[0]
        readonly property real deg: Math.PI / 180
        // The night instant of the reference case whole-earth-night.
        readonly property real june: Date.parse("2024-06-20T12:00:00Z")
        // Half-width of the square window a star's light is summed over, pixels (13×13).
        readonly property int window: 6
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

        function quantile(values, q) {
            const s = values.slice().sort((a, b) => a - b);
            return s[Math.min(s.length - 1, Math.floor(q * (s.length - 1) + 0.5))];
        }

        function mean(values) {
            return values.reduce((a, b) => a + b, 0) / values.length;
        }

        function fmt(v) {
            return Number(v).toFixed(4);
        }

        // The night view of the reference case whole-earth-night: Whole Earth over the antisolar point.
        function nightProps() {
            const sun = Astronomy.subsolarOfDate(june);
            return { time: june, view: "wholeEarth", lat: -sun.lat, lon: wrap180(sun.lon + 180) };
        }

        // Creates an EarthView of the given size and properties, raised above the other views, and
        // waits until it is drawn (with the night sky ready when it is on).
        function create(props, size) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            frameSpy.target = root.Window.window;
            verify(frameSpy.valid, "the test window does not expose frameSwapped");
            const initial = Object.assign({ z: ++zTop, width: size.width, height: size.height, motion: "fixed", timeScale: 0,
                cloudMode: "off", nightSky: false,
                milkyWayMap: Qt.resolvedUrl("../../build/render/fixtures/milkyway-black.ktx").toString() }, props);
            if (props.time !== undefined) {
                initial.clockStart = props.time;
                delete initial.time;
            }
            const view = createTemporaryObject(component, root, initial);
            verify(view, "EarthView could not be instantiated");
            tryVerify(() => view.ready, 30000, "the view did not become ready");
            const effect = findChild(view, "earthEffect");
            verify(effect.status !== ShaderEffect.Error, "shader error: " + effect.log);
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

        // Waits until the view's night sky is drawn (on), with its Milky Way map settled (not loading
        // and, once loaded, shown by an update), or unloaded (off), then for two frames.
        function waitSky(view) {
            if (view.nightSky) {
                tryVerify(() => findChild(view, "nightSky") !== null && findChild(view, "nightSky").ready, 30000,
                    "the night sky did not become ready");
                const milkyWay = findChild(view, "milkyWay"), milkyWayImage = findChild(view, "milkyWayImage");
                tryVerify(() => milkyWayImage.status !== Image.Loading && (milkyWayImage.status !== Image.Ready || milkyWay.shown),
                    30000, "the Milky Way map did not settle");
            } else
                tryVerify(() => findChild(view, "nightSky") === null, 5000, "the night sky is still loaded");
            frames(view);
        }

        function setSky(view, on) {
            view.nightSky = on;
            waitSky(view);
        }

        function setTime(view, t) {
            view.clockStart = t;
            const scheduler = findChild(view, "redrawScheduler");
            tryVerify(() => scheduler.timeMs === t, 5000, "the view did not show the instant");
            frames(view);
        }

        function grab(view) {
            view.z = ++zTop;
            frames(view);
            const image = grabImage(view);
            compare(image.width, view.width, "grabbed image width");
            compare(image.height, view.height, "grabbed image height");
            return image;
        }

        // A fixture star's Earth-fixed direction (sky.mjs skyDirection) and its item position for
        // the camera: { x, y, inFront, e }. The star is at infinity: the direction is projected
        // from far beyond the camera.
        function starScreen(star, t, params, size) {
            const e = Sky.skyDirection(star[0], star[1], t);
            return projectDirection(e, params, size);
        }

        function projectDirection(e, params, size) {
            const c = Camera.cameraBasis(params).position;
            const p = Camera.projectToScreen({ x: c.x + 1e6 * e.x, y: c.y + 1e6 * e.y, z: c.z + 1e6 * e.z }, params,
                size.width, size.height);
            return { x: p.x, y: p.y, inFront: p.inFront, e: e };
        }

        // How far (pixels, at the focal length) a direction lies outside the Earth's limb.
        function limbOutside(e, params, size) {
            const cam = Camera.cameraBasis(params);
            const f = Camera.frameGeometry(params, size.width, size.height).focal;
            const c = { x: -cam.position.x / cam.distance, y: -cam.position.y / cam.distance, z: -cam.position.z / cam.distance };
            const angle = Math.acos(Math.max(-1, Math.min(1, e.x * c.x + e.y * c.y + e.z * c.z)));
            return (angle - Math.asin(1 / cam.distance)) * f;
        }

        // Every fixture star in front of the camera within the item grown by margin pixels:
        // [{ i, star, x, y }].
        function projectedStars(t, params, size, margin) {
            const result = [];
            for (let i = 0; i < Stars.STARS.length; ++i) {
                const p = starScreen(Stars.STARS[i], t, params, size);
                if (p.inFront && p.x > -margin && p.y > -margin && p.x < size.width + margin && p.y < size.height + margin)
                    result.push({ i: i, star: Stars.STARS[i], x: p.x, y: p.y });
            }
            return result;
        }

        // Isolated candidates among projected stars: magnitude in [magMin, magMax], no other fixture
        // star within isolation pixels, at least 20 px inside the frame and 20 px away from the
        // globe's item rectangle.
        function candidates(all, size, rect, magMin, magMax, isolation) {
            const result = [];
            for (const a of all) {
                if (a.star[2] < magMin || a.star[2] > magMax)
                    continue;
                if (a.x < 20 || a.y < 20 || a.x > size.width - 20 || a.y > size.height - 20)
                    continue;
                if (a.x > rect.x - 20 && a.x < rect.x + rect.width + 20 && a.y > rect.y - 20 && a.y < rect.y + rect.height + 20)
                    continue;
                if (all.some(b => b !== a && Math.abs(b.x - a.x) < isolation && Math.abs(b.y - a.y) < isolation))
                    continue;
                result.push(a);
            }
            return result;
        }

        // The light added in the window around the pixel of (x, y): on minus off (black when off is
        // null) as the mean of the linear R, G and B; its centroid and per-axis RMS radius (pixel
        // centres), the linear R and B summed over unsaturated pixels, and whether a channel saturated.
        function windowStats(on, off, x, y) {
            const cx = Math.floor(x), cy = Math.floor(y);
            let sum = 0, sx = 0, sy = 0, sxx = 0, syy = 0, red = 0, blue = 0, saturated = false;
            for (let yy = cy - window; yy <= cy + window; ++yy) {
                for (let xx = cx - window; xx <= cx + window; ++xx) {
                    const r1 = on.red(xx, yy), g1 = on.green(xx, yy), b1 = on.blue(xx, yy);
                    const r = lin(r1) - (off ? lin(off.red(xx, yy)) : 0);
                    const g = lin(g1) - (off ? lin(off.green(xx, yy)) : 0);
                    const b = lin(b1) - (off ? lin(off.blue(xx, yy)) : 0);
                    const v = (r + g + b) / 3;
                    if (r1 === 255 || g1 === 255 || b1 === 255) {
                        saturated = true;
                    } else {
                        red += r;
                        blue += b;
                    }
                    sum += v;
                    sx += v * (xx + 0.5);
                    sy += v * (yy + 0.5);
                    sxx += v * (xx + 0.5) * (xx + 0.5);
                    syy += v * (yy + 0.5) * (yy + 0.5);
                }
            }
            const mx = sx / sum, my = sy / sum;
            return {
                flux: sum, x: mx, y: my,
                rmsX: Math.sqrt(Math.max(sxx / sum - mx * mx, 0)), rmsY: Math.sqrt(Math.max(syy / sum - my * my, 0)),
                red: red, blue: blue, saturated: saturated
            };
        }

        // The ray through the centre of pixel (x, y): its closest approach to the Earth's centre
        // (tca along the ray, m from the centre) and the angle of one pixel, as shaders/earth.frag.
        function rayGeometry(params, size) {
            return { cam: Camera.cameraBasis(params), frame: Camera.frameGeometry(params, size.width, size.height) };
        }

        function pixelRay(g, x, y) {
            const f = g.frame.focal, cam = g.cam;
            const a = (x + 0.5 - g.frame.centerX) / f, b = (g.frame.centerY - y - 0.5) / f;
            const qx = cam.forward.x + a * cam.right.x + b * cam.up.x;
            const qy = cam.forward.y + a * cam.right.y + b * cam.up.y;
            const qz = cam.forward.z + a * cam.right.z + b * cam.up.z;
            const l = Math.sqrt(qx * qx + qy * qy + qz * qz);
            const p = cam.position;
            const tca = -(p.x * qx + p.y * qy + p.z * qz) / l;
            const m = Math.sqrt(Math.max(p.x * p.x + p.y * p.y + p.z * p.z - tca * tca, 0));
            return { tca: tca, m: m, pixelAngle: 1 / f / l };
        }

        function initTestCase() {
            console.log("GraphicsInfo: api " + GraphicsInfo.api + ", OpenGL " + GraphicsInfo.majorVersion + "."
                + GraphicsInfo.minorVersion + ", profile " + GraphicsInfo.profile);
            verify(Stars.STARS.length > 9000, "the star fixture holds the catalogue: " + Stars.STARS.length);
        }

        // --- (a) The Earth's disc unchanged, nothing darkened ------------------------------

        function test_discUnchanged_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        function test_discUnchanged(data) {
            const view = create(nightProps(), data.size);
            const off = grab(view);
            setSky(view, true);
            const on = grab(view);
            const g = rayGeometry(view.cameraParams, data.size);
            let disc = 0, discChanged = 0, darker = 0, brighter = 0;
            for (let y = 0; y < data.size.height; ++y) {
                for (let x = 0; x < data.size.width; ++x) {
                    const r0 = off.red(x, y), g0 = off.green(x, y), b0 = off.blue(x, y);
                    const r1 = on.red(x, y), g1 = on.green(x, y), b1 = on.blue(x, y);
                    if (r1 < r0 || g1 < g0 || b1 < b0)
                        ++darker;
                    const ray = pixelRay(g, x, y);
                    if (ray.tca > 0 && (1 - ray.m) / ray.tca > 3 * ray.pixelAngle) {
                        ++disc;
                        if (r0 !== r1 || g0 !== g1 || b0 !== b1)
                            ++discChanged;
                    } else if (r1 > r0 || g1 > g0 || b1 > b0) {
                        ++brighter;
                    }
                }
            }
            console.log("starfield (a) " + data.tag + ": disc pixels " + disc + ", changed " + discChanged
                + "; pixels outside the disc brightened " + brighter + "; darkened anywhere " + darker);
            verify(disc > 10000, "the disc is in view: " + disc);
            compare(discChanged, 0, "stars drawn over the Earth's disc");
            compare(darker, 0, "the night sky darkened a pixel");
            verify(brighter > 20, "stars outside the disc: " + brighter);
        }

        // --- (b) A star on the lit-limb glow --------------------------------------------------

        function test_starOnGlow() {
            const size = landscape;
            const t0 = june;
            let found = null;
            for (let k = 0; k < 360 && !found; ++k) {
                const t = t0 + k * 240000;
                const sunPoint = Astronomy.subsolarOfDate(t), sun = Astronomy.latLonToVec(sunPoint.lat, sunPoint.lon);
                const params = Object.assign({}, Camera.VIEWS.wholeEarth, { zoom: 0.9, lat: 0, lon: wrap180(sunPoint.lon - 90) });
                const cam = Camera.cameraBasis(params);
                const c = { x: -cam.position.x / cam.distance, y: -cam.position.y / cam.distance, z: -cam.position.z / cam.distance };
                for (const star of Stars.STARS) {
                    if (star[2] >= 4)
                        break;
                    const p = starScreen(star, t, params, size);
                    if (!p.inFront || p.x < 20 || p.y < 20 || p.x > size.width - 20 || p.y > size.height - 20)
                        continue;
                    const outside = limbOutside(p.e, params, size);
                    if (!(outside > 1.5 && outside < 4))
                        continue;
                    // The limb point next to the star: its direction without the part along the view axis.
                    const ec = p.e.x * c.x + p.e.y * c.y + p.e.z * c.z;
                    const n = { x: p.e.x - ec * c.x, y: p.e.y - ec * c.y, z: p.e.z - ec * c.z };
                    const nl = Math.hypot(n.x, n.y, n.z);
                    if ((n.x * sun.x + n.y * sun.y + n.z * sun.z) / nl > 0.3) {
                        found = { t: t, star: star, lon: params.lon, outside: outside };
                        break;
                    }
                }
            }
            verify(found, "a star of V < 4 next to the lit limb");
            compare(Sky.exposureAt(0, found.lon, found.t).dark, 0, "the camera is over the day side");
            const view = create({ time: found.t, view: "wholeEarth", lat: 0, lon: found.lon, zoom: 0.9 }, size);
            const off = grab(view);
            setSky(view, true);
            const on = grab(view);
            const p = starScreen(found.star, found.t, view.cameraParams, size);
            const x = Math.floor(p.x), y = Math.floor(p.y);
            const glow = [off.red(x, y), off.green(x, y), off.blue(x, y)];
            const both = [on.red(x, y), on.green(x, y), on.blue(x, y)];
            console.log("starfield (b): star V " + found.star[2] + " at " + fmt(found.outside) + " px outside the lit limb, "
                + new Date(found.t).toISOString() + "; glow only " + JSON.stringify(glow) + ", glow and star " + JSON.stringify(both));
            verify(Math.max(glow[0], glow[1], glow[2]) > 10, "the glow is there at the star");
            verify(both[0] >= glow[0] && both[1] >= glow[1] && both[2] >= glow[2], "no channel darkened");
            verify(both[0] + both[1] + both[2] > glow[0] + glow[1] + glow[2] + 20, "the star adds onto the glow");
        }

        // --- (c) A setting star fades continuously --------------------------------------------

        function test_settingStar() {
            const size = landscape;
            const props = nightProps();
            const t0 = props.time;
            const off = create(props, size);
            const on = create(Object.assign({ nightSky: true }, props), size);
            const params = on.cameraParams;
            const all = projectedStars(t0, params, size, 0);
            const outsideAt = (star, t) => limbOutside(Sky.skyDirection(star[0], star[1], t), params, size);
            let set = null;
            // Unsaturated bright stars first (V 2.5–3.5), then the brighter ones.
            const order = Stars.STARS.filter(s => s[2] >= 2.5 && s[2] < 3.5).concat(Stars.STARS.filter(s => s[2] < 2.5));
            for (const star of order) {
                const o0 = outsideAt(star, t0), o1 = outsideAt(star, t0 + 1000);
                if (!(o1 < o0) || o0 <= 0)
                    continue;
                // Newton iteration on the instant the star's centre reaches the limb.
                let t = t0;
                for (let it = 0; it < 30; ++it) {
                    const a = outsideAt(star, t), rate = (outsideAt(star, t + 1000) - a) / 1000;
                    if (!(rate < 0)) {
                        t = NaN;
                        break;
                    }
                    t -= a / rate;
                    if (Math.abs(a) < 1e-4)
                        break;
                }
                if (!isFinite(t) || t < t0 || t > t0 + 6 * 3600000)
                    continue;
                const pc = starScreen(star, t, params, size);
                if (!pc.inFront || pc.x < 40 || pc.y < 40 || pc.x > size.width - 40 || pc.y > size.height - 40)
                    continue;
                // No other star near the crossing.
                const near = projectedStars(t, params, size, 0).filter(b => b.star !== star
                    && Math.abs(b.x - pc.x) < 12 && Math.abs(b.y - pc.y) < 12);
                if (near.length > 0)
                    continue;
                set = { star: star, tCross: t, rate: outsideAt(star, t + 1000) - outsideAt(star, t) };
                break;
            }
            verify(set, "a bright star setting behind the dark limb within 6 hours");
            verify(all.length > 0);
            const fluxes = [];
            for (let k = -16; k <= 16; ++k) {
                // 0.25 px steps of the star's distance outside the limb, from +4 px to −4 px.
                const t = set.tCross + k * 0.25 / -set.rate * 1000;
                off.clockStart = t;
                on.clockStart = t;
                tryVerify(() => findChild(off, "redrawScheduler").timeMs === t && findChild(on, "redrawScheduler").timeMs === t, 5000,
                    "the views did not show the instant");
                const imageOff = grab(off), imageOn = grab(on);
                const p = starScreen(set.star, t, params, size);
                fluxes.push({ outside: outsideAt(set.star, t), flux: windowStats(imageOn, imageOff, p.x, p.y).flux });
            }
            const f0 = fluxes[0].flux;
            let maxStep = 0;
            for (let k = 1; k < fluxes.length; ++k)
                maxStep = Math.max(maxStep, Math.abs(fluxes[k].flux - fluxes[k - 1].flux) / f0);
            const atLimb = fluxes[16].flux / f0, behind = fluxes[fluxes.length - 1].flux / f0;
            console.log("starfield (c): star V " + set.star[2] + " crossing the limb at " + new Date(set.tCross).toISOString()
                + "; flux relative to 4 px outside, by px outside the limb: "
                + fluxes.map(q => q.outside.toFixed(2) + ":" + (q.flux / f0).toFixed(3)).join(" "));
            console.log("starfield (c): with the centre on the limb " + fmt(atLimb) + ", largest change per 0.25 px step "
                + fmt(maxStep) + ", left 4 px behind the limb " + fmt(behind));
            verify(f0 > 0, "the star is visible outside the limb");
            verify(atLimb > 0.35 && atLimb < 0.65, "half the light with the centre on the limb: " + atLimb);
            verify(maxStep <= 0.15, "no step in brightness at the limb: " + maxStep);
            verify(behind <= 0.03, "hidden 4 px behind the limb: " + behind);
        }

        // --- (d) Camera inside the atmosphere shell -------------------------------------------

        function test_insideShell() {
            const size = landscape;
            const view = create({ time: Date.parse("2024-12-21T00:00:00Z"), view: "horizon", lat: 45, lon: 10, zoom: 12, pitch: 75 }, size);
            verify(Camera.cameraBasis(view.cameraParams).distance < Camera.ATMOSPHERE_RADIUS, "the camera is inside the shell");
            const off = grab(view);
            setSky(view, true);
            const on = grab(view);
            const g = rayGeometry(view.cameraParams, size);
            let ground = 0, groundChanged = 0, above = 0;
            for (let y = 0; y < size.height; ++y) {
                for (let x = 0; x < size.width; ++x) {
                    const ray = pixelRay(g, x, y);
                    const differs = off.red(x, y) !== on.red(x, y) || off.green(x, y) !== on.green(x, y) || off.blue(x, y) !== on.blue(x, y);
                    if (ray.tca > 0 && ray.m < 0.999) {
                        ++ground;
                        if (differs)
                            ++groundChanged;
                    } else if (differs) {
                        ++above;
                    }
                }
            }
            console.log("starfield (d): camera distance " + fmt(g.cam.distance) + "; ground pixels " + ground + ", changed "
                + groundChanged + "; pixels above the horizon gaining light " + above);
            verify(ground > 1000, "the ground is in view: " + ground);
            compare(groundChanged, 0, "stars drawn over the ground");
            verify(above > 10, "stars above the horizon: " + above);
        }

        // --- (e) Flux constant over sub-pixel rotations ----------------------------------------

        function test_fluxConstant_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        function test_fluxConstant(data) {
            const size = data.size;
            const props = nightProps();
            const t0 = props.time;
            const view = create(Object.assign({ nightSky: true }, props), size);
            const params = view.cameraParams;
            const rect = Camera.globeScreenRect(params, size.width, size.height);
            const all = projectedStars(t0, params, size, 12);
            let picked = candidates(all, size, rect, 4.8, 6.3, 10);
            // The step: the fastest candidate moves 0.15 px per step; keep the stars that move at
            // least 0.8 px over the ten steps.
            const speed = c => {
                const p = starScreen(c.star, t0 + 1000, params, size);
                return Math.hypot(p.x - c.x, p.y - c.y) / 1000;
            };
            const fastest = Math.max.apply(null, picked.map(speed));
            const stepMs = 0.15 / fastest;
            picked = picked.filter(c => speed(c) * stepMs * 10 >= 0.8).slice(0, 60);
            verify(picked.length >= 20, "isolated faint stars: " + picked.length);
            const fluxes = picked.map(() => []);
            const saturated = picked.map(() => false);
            for (let k = 0; k <= 10; ++k) {
                if (k > 0)
                    setTime(view, t0 + k * stepMs);
                const image = grab(view);
                picked.forEach((c, j) => {
                    const s = windowStats(image, null, c.x, c.y);
                    fluxes[j].push(s.flux);
                    saturated[j] = saturated[j] || s.saturated;
                });
            }
            const variation = [];
            fluxes.forEach((f, j) => {
                if (saturated[j])
                    return;
                variation.push((Math.max.apply(null, f) - Math.min.apply(null, f)) / mean(f));
            });
            verify(variation.length >= 20, "unsaturated stars: " + variation.length);
            const median = quantile(variation, 0.5), p95 = quantile(variation, 0.95);
            console.log("starfield (e) " + data.tag + ": " + variation.length + " stars, step " + fmt(stepMs) + " ms (at most "
                + fmt(fastest * stepMs) + " px), relative flux variation median " + fmt(median) + ", p95 " + fmt(p95));
            verify(median <= 0.02, "median flux variation " + median);
            verify(p95 <= 0.04, "p95 flux variation " + p95);
        }

        // --- (f) Sigma at least 0.7 px; size and flux with the device pixel ratio --------------

        function test_starImage() {
            const size = landscape;
            const props = nightProps();
            const view = create(Object.assign({ nightSky: true }, props), size);
            const params = view.cameraParams;
            const rect = Camera.globeScreenRect(params, size.width, size.height);
            const picked = candidates(projectedStars(props.time, params, size, 16), size, rect, 4.8, 6.3, 14).slice(0, 40);
            verify(picked.length >= 10, "isolated faint stars: " + picked.length);
            const measure = image => picked.map(c => windowStats(image, null, c.x, c.y));
            const one = measure(grab(view));
            const sky = findChild(view, "nightSky");
            compare(findChild(view, "starField").minSigmaPx, 0.7);
            sky.sizeScale = 2;
            frames(view);
            const two = measure(grab(view));
            const rms = s => (s.rmsX + s.rmsY) / 2;
            const rms1 = quantile(one.map(rms), 0.5), rms2 = quantile(two.map(rms), 0.5);
            const ratio = quantile(picked.map((c, j) => two[j].flux / one[j].flux), 0.5);
            console.log("starfield (f): " + picked.length + " stars; median RMS radius per axis " + fmt(rms1) + " px at size scale 1 (expected "
                + fmt(Math.sqrt(0.49 + 1 / 12)) + "), " + fmt(rms2) + " px at size scale 2; median flux ratio " + fmt(ratio));
            verify(Math.abs(rms1 - Math.sqrt(0.49 + 1 / 12)) <= 0.08, "sigma 0.7 px: RMS " + rms1);
            verify(Math.abs(rms2 - 1.43) <= 0.12, "sigma 1.4 px at size scale 2: RMS " + rms2);
            verify(ratio >= 3.6 && ratio <= 4.4, "flux with the area: " + ratio);
        }

        // --- (g) True, precessed directions -------------------------------------------------------

        function test_directions() {
            const size = landscape;
            const props = nightProps();
            const t = props.time;
            const view = create(Object.assign({ nightSky: true }, props), size);
            const params = view.cameraParams;
            const rect = Camera.globeScreenRect(params, size.width, size.height);
            const picked = candidates(projectedStars(t, params, size, 12), size, rect, 2, 5, 10).slice(0, 60);
            verify(picked.length >= 20, "isolated stars: " + picked.length);
            const image = grab(view);
            const errors = [], unprecessed = [];
            for (const c of picked) {
                const s = windowStats(image, null, c.x, c.y);
                errors.push(Math.hypot(s.x - c.x, s.y - c.y));
                const q = projectDirection(Sky.siderealDirection(c.star[0], c.star[1], t), params, size);
                unprecessed.push(Math.hypot(q.x - c.x, q.y - c.y));
            }
            const p95 = quantile(errors, 0.95), apart = mean(unprecessed);
            console.log("starfield (g): " + picked.length + " stars; centroid against the precessed direction: median "
                + fmt(quantile(errors, 0.5)) + " px, p95 " + fmt(p95) + " px; the unprecessed direction lies " + fmt(apart) + " px away on average");
            verify(p95 <= 0.25, "stars at their precessed directions: p95 " + p95);
            verify(apart >= 2.5, "precession is applied: " + apart);
        }

        // --- (h) Exposure rule ---------------------------------------------------------------------

        function test_exposure() {
            const size = landscape;
            const t1 = Date.parse("2024-03-20T00:00:00Z");
            const lon = wrap180(Astronomy.subsolarOfDate(t1).lon + 180);
            // 182 sidereal days later: the same stars at the same Earth-fixed place, the camera on the day side.
            const t2 = t1 + 182 * 86164.0905 * 1000;
            const e1 = Sky.exposureAt(0, lon, t1), e2 = Sky.exposureAt(0, lon, t2);
            compare(e1.dark, 1, "night at t1");
            compare(e2.dark, 0, "day at t2");
            const view = create({ time: t1, view: "wholeEarth", lat: 0, lon: lon, nightSky: true }, size);
            const params = view.cameraParams;
            const rect = Camera.globeScreenRect(params, size.width, size.height);
            // Stars of upstream's smallest size at both exposures (lum ≤ 0.6), so the flux follows the peak.
            const picked = candidates(projectedStars(t1, params, size, 12), size, rect, 5.0, 6.0, 10).slice(0, 40);
            const night = grab(view);
            setTime(view, t2);
            const day = grab(view);
            const ratios = [];
            for (const c of picked) {
                const p2 = starScreen(c.star, t2, params, size);
                const s1 = windowStats(night, null, c.x, c.y), s2 = windowStats(day, null, p2.x, p2.y);
                if (!s1.saturated && s2.flux > 0)
                    ratios.push(s1.flux / s2.flux);
            }
            verify(ratios.length >= 10, "unsaturated stars: " + ratios.length);
            const expected = Math.pow(e1.starExposure / e2.starExposure, 0.7);
            const median = quantile(ratios, 0.5);
            console.log("starfield (h): " + ratios.length + " stars; exposure " + fmt(e1.starExposure) + " at night, " + fmt(e2.starExposure)
                + " by day; median flux ratio " + fmt(median) + ", expected " + fmt(expected));
            verify(Math.abs(median / expected - 1) <= 0.1, "flux ratio " + median + " against " + expected);
        }

        // --- (i) Colour from B−V ---------------------------------------------------------------------

        // A day-side Whole Earth camera that shows the star isolated beside the globe, searched over
        // the days of 2024 and longitude offsets: { t, lat, lon } or null.
        function dayCameraFor(star) {
            for (let day = 0; day < 366; day += 6) {
                const t = Date.UTC(2024, 0, 1, 12) + day * 86400000;
                const e = Sky.skyDirection(star[0], star[1], t);
                // Behind the Earth as seen from the camera: the camera stands near the opposite direction.
                const lat = -Math.asin(e.y) / deg, lonOpposite = wrap180(Math.atan2(e.z, -e.x) / deg);
                for (const offset of [16, -16, 20, -20, 24, -24]) {
                    const lon = wrap180(lonOpposite + offset);
                    if (Sky.exposureAt(lat, lon, t).dark !== 0)
                        continue;
                    const params = Object.assign({}, Camera.VIEWS.wholeEarth, { lat: lat, lon: lon });
                    const rect = Camera.globeScreenRect(params, landscape.width, landscape.height);
                    const p = starScreen(star, t, params, landscape);
                    if (candidates([{ star: star, x: p.x, y: p.y }], landscape, rect, star[2], star[2], 10).length === 0)
                        continue;
                    const all = projectedStars(t, params, landscape, 12);
                    const found = candidates(all, landscape, rect, star[2], star[2], 10).filter(c => c.star === star);
                    if (found.length > 0)
                        return { t: t, lat: lat, lon: lon };
                }
            }
            return null;
        }

        function test_colour_data() {
            return [
                { tag: "red", test: star => star[3] >= 1.5, minRatio: 1.6, maxRatio: Infinity },
                { tag: "blue", test: star => star[3] <= -0.1, minRatio: 0, maxRatio: 0.85 }
            ];
        }

        function test_colour(data) {
            const stars = Stars.STARS.filter(s => s[2] >= 1 && s[2] <= 4 && data.test(s));
            let camera = null, star = null;
            for (const s of stars) {
                camera = dayCameraFor(s);
                if (camera) {
                    star = s;
                    break;
                }
            }
            verify(camera, "a day-side camera that shows an isolated " + data.tag + " star");
            const view = create({ time: camera.t, view: "wholeEarth", lat: camera.lat, lon: camera.lon, nightSky: true }, landscape);
            const image = grab(view);
            const p = starScreen(star, camera.t, view.cameraParams, landscape);
            const s = windowStats(image, null, p.x, p.y);
            const ratio = s.red / s.blue;
            console.log("starfield (i) " + data.tag + ": star V " + star[2] + ", B−V " + star[3] + " at " + new Date(camera.t).toISOString()
                + "; linear R/B " + fmt(ratio) + " (R " + fmt(s.red) + ", B " + fmt(s.blue) + ")");
            verify(s.blue > 0 && s.red > 0, "the star is drawn");
            verify(ratio >= data.minRatio && ratio <= data.maxRatio, data.tag + " star R/B " + ratio);
        }

        // --- (j) Zero cost off -----------------------------------------------------------------------

        function test_offLoadsNothing() {
            const view = create(nightProps(), landscape);
            compare(findChild(view, "nightSkyLoader").active, false);
            compare(findChild(view, "nightSky"), null, "no night-sky item with the night sky off");
            compare(findChild(view, "starTableImage"), null, "no star table with the night sky off");
        }
    }
}
