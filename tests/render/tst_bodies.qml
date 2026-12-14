// SPDX-License-Identifier: MIT
// Headless render tests of the bodies shown instead of the Earth (EarthView.body, shaders/body.frag),
// every case in a 16:9 landscape (320×180) and a 9:16 portrait (180×320) frame:
// - reference cases with the shipped body maps, saved as build/render/body-<case>-<orientation>.png
//   for tools/render-test.sh to compare against tests/render/reference/: each body over the latitude
//   of its first place in the motion "sun" at a fixed instant, Saturn with its rings open (2032) and
//   near the ring-plane crossing (2025);
// - assertions on rendered pixels with fixture maps (build/render/fixtures/planets/: a uniform grey
//   map per body, Saturn's ring strip opaque white and, in half/, at alpha 128), each position
//   computed here from camera.mjs and the body's Sun (astronomy.mjs bodyState): the lit side
//   brighter than the night side, the Moon's night-side ambient, Venus's halo outside the lit limb
//   (none for the Moon), Saturn's ring drawn over the planet, the rings' shadow on the planet, the
//   planet's shadow on the rings, the half-transparent ring at half the opaque ring's value (the
//   ring map arrives premultiplied), the disc and the opaque rings hiding the night sky, and only the
//   shown body's maps held (no Earth map with a body, no body map with the Earth).
// Every view has cloud mode "off" (or "bundled" where a cloud map must be released) and the night sky
// off unless a case turns it on.
import QtQuick
import QtTest
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/astronomy.mjs" as Astronomy
import "../../build/package/contents/ui/bodylook.mjs" as BodyLook
import "../../build/package/contents/ui/sky.mjs" as Sky

// TestCase itself is invisible, so the views under test are parented to this visible root,
// which is large enough for both orientations.
Item {
    id: root

    width: 320
    height: 320

    TestCase {
        id: testCase

        name: "Bodies"
        when: windowShown

        readonly property var orientations: [
            { name: "landscape", width: 320, height: 180 },
            { name: "portrait", width: 180, height: 320 }
        ]
        readonly property int blackMax: 2

        // The reference cases: each body over the latitude of its first place, motion "sun", Whole
        // Earth (Saturn with its fit), at the given instant.
        readonly property var referenceCases: [
            { tag: "moon", body: "moon", time: "2026-01-28T20:00:00Z" },
            { tag: "mercury", body: "mercury", time: "2026-01-15T12:00:00Z" },
            { tag: "venus", body: "venus", time: "2026-01-15T12:00:00Z" },
            { tag: "mars", body: "mars", time: "2026-01-15T06:00:00Z" },
            { tag: "jupiter", body: "jupiter", time: "2026-01-15T12:00:00Z" },
            // The Sun 26.7° south of the ring plane (astronomy.mjs bodyState).
            { tag: "saturn-rings-open", body: "saturn", time: "2032-07-01T00:00:00Z" },
            // The Sun 0.16° south of the ring plane.
            { tag: "saturn-ring-plane-crossing", body: "saturn", time: "2025-05-15T00:00:00Z" },
            { tag: "uranus", body: "uranus", time: "2026-01-15T12:00:00Z" },
            { tag: "neptune", body: "neptune", time: "2026-01-15T12:00:00Z" }
        ]

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        // --- Helpers ------------------------------------------------------------------

        function localPath(relative) {
            const url = Qt.resolvedUrl(relative).toString();
            return decodeURIComponent(url.replace(/^file:\/\//, ""));
        }

        function fixture(name) {
            return Qt.resolvedUrl("../../build/render/fixtures/" + name).toString();
        }

        function wrap180(a) {
            return ((a % 360) + 540) % 360 - 180;
        }

        function add(a, b) {
            return { x: a.x + b.x, y: a.y + b.y, z: a.z + b.z };
        }

        function sub(a, b) {
            return { x: a.x - b.x, y: a.y - b.y, z: a.z - b.z };
        }

        function scale(a, s) {
            return { x: a.x * s, y: a.y * s, z: a.z * s };
        }

        function dot(a, b) {
            return a.x * b.x + a.y * b.y + a.z * b.z;
        }

        function norm(a) {
            return scale(a, 1 / Math.sqrt(dot(a, a)));
        }

        // The body's Sun at the instant (ms), a unit vector in the body's frame.
        function sunOf(body, t) {
            const s = Astronomy.bodyState(body, t).sun;
            return { lat: s.lat, lon: s.lon, dir: Astronomy.latLonToVec(s.lat, s.lon) };
        }

        // Creates an EarthView of the given size and properties without waiting for it; props.time
        // (ISO text) is the instant shown, the clock standing still.
        function create(props, size) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            frameSpy.target = root.Window.window;
            const initial = Object.assign({ width: size.width, height: size.height, motion: "fixed", timeScale: 0, cloudMode: "off",
                nightSky: false }, props);
            if (props.time !== undefined) {
                initial.clockStart = new Date(props.time).getTime();
                delete initial.time;
            }
            const view = createTemporaryObject(component, root, initial);
            verify(view, "EarthView could not be instantiated");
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

        // Waits until the view's night sky is drawn (on), with its Milky Way map settled, or unloaded.
        function waitSky(view) {
            if (view.nightSky) {
                tryVerify(() => findChild(view, "nightSky") !== null && findChild(view, "nightSky").ready, 30000,
                    "the night sky did not become ready");
                const milkyWay = findChild(view, "milkyWay"), milkyWayImage = findChild(view, "milkyWayImage");
                tryVerify(() => milkyWayImage.status !== Image.Loading && (milkyWayImage.status !== Image.Ready || milkyWay.shown),
                    30000, "the Milky Way map did not settle");
            } else {
                tryVerify(() => findChild(view, "nightSky") === null, 5000, "the night sky is still loaded");
            }
        }

        // Renders the view and grabs it: { view, image, params, width, height }.
        function render(props, size) {
            const view = create(props, size);
            tryVerify(() => view.ready, 30000, "the view did not become ready");
            const effect = findChild(view, view.effectiveBody === "earth" ? "earthEffect" : "bodyEffect");
            verify(effect.status !== ShaderEffect.Error, "shader error: " + effect.log);
            waitSky(view);
            return grabView(view, size);
        }

        function grabView(view, size) {
            frames(view);
            const grab = grabImage(view);
            compare(grab.width, size.width, "grabbed image width");
            compare(grab.height, size.height, "grabbed image height");
            return { view: view, image: grab, params: view.cameraParams, width: size.width, height: size.height };
        }

        // Fixture props: the body's grey map (and the white ring strip) from the fixture directory.
        function fixtureProps(body, time, lat, lon, extra) {
            return Object.assign({ body: body, time: time, lat: lat, lon: lon, bodyMapBase: fixture("planets/") }, extra || {});
        }

        function luminance(img, x, y) {
            return 0.2126 * img.red(x, y) + 0.7152 * img.green(x, y) + 0.0722 * img.blue(x, y);
        }

        function maxChannel(img, x, y) {
            return Math.max(img.red(x, y), img.green(x, y), img.blue(x, y));
        }

        function minChannel(img, x, y) {
            return Math.min(img.red(x, y), img.green(x, y), img.blue(x, y));
        }

        function project(r, point) {
            return Camera.projectToScreen(point, r.params, r.width, r.height);
        }

        function inside(r, s, margin) {
            return s.inFront && s.x >= margin && s.x <= r.width - margin && s.y >= margin && s.y <= r.height - margin;
        }

        // The view ray through the item point (x, y): { o, d }.
        function ray(params, width, height, x, y) {
            const basis = Camera.cameraBasis(params);
            const frame = Camera.frameGeometry(params, width, height);
            const a = (x - frame.centerX) / frame.focal, b = (frame.centerY - y) / frame.focal;
            return { o: basis.position, d: norm(add(basis.forward, add(scale(basis.right, a), scale(basis.up, b)))) };
        }

        // The ray against the unit sphere: { m, t } (closest approach, distance to the hit or Infinity).
        function hitSphere(rr) {
            const tca = -dot(rr.o, rr.d);
            const m = Math.sqrt(Math.max(dot(rr.o, rr.o) - tca * tca, 0));
            return { m: m, t: tca > 0 && m < 1 ? tca - Math.sqrt(1 - m * m) : Infinity };
        }

        // The ray against the ring plane y = 0: { t, r } (t Infinity when it does not meet it ahead).
        function hitRingPlane(rr) {
            if (Math.abs(rr.d.y) < 1e-9)
                return { t: Infinity, r: Infinity };
            const t = -rr.o.y / rr.d.y;
            if (!(t > 0))
                return { t: Infinity, r: Infinity };
            const p = add(rr.o, scale(rr.d, t));
            return { t: t, r: Math.hypot(p.x, p.z) };
        }

        // Whether the ring point R lies in the planet's shadow (the shader's test).
        function inPlanetShadow(R, S) {
            const b = dot(R, S), c = dot(R, R) - 1, disc = b * b - c;
            return disc > 0 && -b - Math.sqrt(disc) > 0;
        }

        // The ring radius where the ray from the surface point P towards the Sun meets the ring plane,
        // or Infinity.
        function ringShadowRadius(P, S) {
            if (Math.abs(S.y) < 1e-4)
                return Infinity;
            const t = -P.y / S.y;
            if (!(t > 0))
                return Infinity;
            const q = add(P, scale(S, t));
            return Math.hypot(q.x, q.z);
        }

        // --- References ----------------------------------------------------------------

        function test_reference_data() {
            const rows = [];
            for (const c of referenceCases) {
                for (const o of orientations)
                    rows.push({ tag: c.tag + "-" + o.name, body: c.body, time: c.time, size: o });
            }
            return rows;
        }

        function test_reference(data) {
            const r = render({ body: data.body, time: data.time, motion: "sun", lat: BodyLook.firstPlace(data.body).lat,
                view: "wholeEarth" }, data.size);
            compare(r.view.shownBody, data.body);
            verify(findChild(r.view, "bodyEffect").visible);
            r.image.save(localPath("../../build/render/body-" + data.tag + ".png"));
        }

        // --- Light ---------------------------------------------------------------------

        function test_dayAndNight_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // The camera above the terminator: a place 40° towards the Sun is lit, a place 40° away from
        // it dark; the Moon's night side keeps its ambient, Mars's is far darker.
        function test_dayAndNight(data) {
            const t = new Date("2026-01-15T06:00:00Z").getTime();
            const results = {};
            for (const body of ["mars", "moon"]) {
                const sun = sunOf(body, t);
                const camLon = wrap180(sun.lon + 90);
                const r = render(fixtureProps(body, "2026-01-15T06:00:00Z", 0, camLon), data.size);
                const lit = project(r, Astronomy.latLonToVec(0, wrap180(camLon - 40)));
                const night = project(r, Astronomy.latLonToVec(0, wrap180(camLon + 40)));
                verify(inside(r, lit, 2) && inside(r, night, 2), "both places in frame");
                verify(dot(Astronomy.latLonToVec(0, wrap180(camLon - 40)), sun.dir) > 0.5, "the lit place faces the Sun");
                verify(dot(Astronomy.latLonToVec(0, wrap180(camLon + 40)), sun.dir) < -0.5, "the night place faces away");
                const lx = Math.floor(lit.x), ly = Math.floor(lit.y), nx = Math.floor(night.x), ny = Math.floor(night.y);
                results[body] = { lit: luminance(r.image, lx, ly), night: luminance(r.image, nx, ny), nightBlue: r.image.blue(nx, ny) };
                verify(results[body].lit > results[body].night + 60, body + ": lit " + results[body].lit + ", night " + results[body].night);
            }
            console.log("bodies: day and night " + JSON.stringify(results));
            verify(results.moon.nightBlue >= 6, "the Moon's night side keeps its ambient: blue " + results.moon.nightBlue);
            verify(results.moon.night > results.mars.night, "Mars's ambient is weaker than the Moon's");
        }

        function test_halo_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // Just outside the lit limb, towards the Sun: Venus's halo, nothing around the Moon. The pixel
        // is the one nearest the Sun's direction whose centre's ray passes the centre at 1.01 to 1.024
        // radii (inside the halo shell of 1.025, clear of the disc's edge coverage).
        function test_halo(data) {
            const t = new Date("2026-01-15T12:00:00Z").getTime();
            const values = {};
            for (const body of ["venus", "moon"]) {
                const sun = sunOf(body, t);
                const r = render(fixtureProps(body, "2026-01-15T12:00:00Z", 0, wrap180(sun.lon + 90)), data.size);
                const basis = Camera.cameraBasis(r.params);
                const n = norm(basis.position), d = Math.sqrt(dot(basis.position, basis.position));
                // The limb point of the unit sphere in the direction of the Sun, and one at 1.1 radii.
                const limbAt = (R) => {
                    const along = R * R / d, across = Math.sqrt(R * R - along * along);
                    const u = norm(sub(sun.dir, scale(n, dot(sun.dir, n))));
                    return project(r, add(scale(n, along), scale(u, across)));
                };
                const a = limbAt(1.015);
                let pixel = null, best = -2;
                for (let y = Math.floor(a.y) - 6; y <= Math.floor(a.y) + 6; ++y) {
                    for (let x = Math.floor(a.x) - 6; x <= Math.floor(a.x) + 6; ++x) {
                        const rr = ray(r.params, r.width, r.height, x + 0.5, y + 0.5);
                        const tca = -dot(rr.o, rr.d), m = hitSphere(rr).m;
                        const towardsSun = dot(norm(add(rr.o, scale(rr.d, tca))), sun.dir);
                        if (m >= 1.01 && m < 1.024 && towardsSun > best) {
                            best = towardsSun;
                            pixel = { x: x, y: y };
                        }
                    }
                }
                verify(pixel, "a pixel just outside the lit limb");
                verify(inside(r, { x: pixel.x, y: pixel.y, inFront: true }, 2), "the pixel is in frame");
                values[body] = maxChannel(r.image, pixel.x, pixel.y);
            }
            console.log("bodies: just outside the lit limb " + JSON.stringify(values));
            verify(values.venus > 40, "Venus's halo: " + values.venus);
            verify(values.moon <= blackMax, "no halo around the Moon: " + values.moon);
        }

        // --- Saturn's rings --------------------------------------------------------------

        readonly property string ringsOpen: "2032-07-01T00:00:00Z"

        function test_ringInFront_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // From the lit side of the rings: a ring point in front of the planet shows the opaque white
        // ring, lit and not in the planet's shadow.
        function test_ringInFront(data) {
            const t = new Date(ringsOpen).getTime();
            const sun = sunOf("saturn", t);
            const r = render(fixtureProps("saturn", ringsOpen, -25, sun.lon), data.size);
            verify(r.params.zoom < 0.32, "Saturn's fit halves the zoom: " + r.params.zoom);
            let found = null;
            for (let y = 3; y < r.height - 3 && !found; ++y) {
                for (let x = 3; x < r.width - 3 && !found; ++x) {
                    const rr = ray(r.params, r.width, r.height, x + 0.5, y + 0.5);
                    const planet = hitSphere(rr), ring = hitRingPlane(rr);
                    if (planet.m < 0.8 && ring.t < planet.t && ring.r > 1.4 && ring.r < 2.1
                        && !inPlanetShadow(add(rr.o, scale(rr.d, ring.t)), sun.dir))
                        found = { x: x, y: y, r: ring.r };
                }
            }
            verify(found, "a ring point in front of the planet");
            const c = minChannel(r.image, found.x, found.y);
            console.log("bodies: ring in front of the planet at " + JSON.stringify(found) + ": " + c);
            verify(c >= 240, "the opaque white ring is drawn over the planet: " + c);
        }

        function test_ringShadowOnPlanet_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // The camera north of the ring plane, the Sun south of it: a place at 20° N on the sub-solar
        // meridian lies in the rings' shadow, a place at 2° N does not; neither is hidden by the rings.
        function test_ringShadowOnPlanet(data) {
            const t = new Date(ringsOpen).getTime();
            const sun = sunOf("saturn", t);
            const r = render(fixtureProps("saturn", ringsOpen, 25, sun.lon), data.size);
            const shadowed = Astronomy.latLonToVec(20, sun.lon), lit = Astronomy.latLonToVec(2, sun.lon);
            const rs = ringShadowRadius(shadowed, sun.dir), rl = ringShadowRadius(lit, sun.dir);
            verify(rs > 1.3 && rs < 2.2, "20° N is in the rings' shadow (radius " + rs + ")");
            verify(!(rl > 1.22 && rl < 2.32), "2° N is not (radius " + rl + ")");
            const ps = project(r, shadowed), pl = project(r, lit);
            verify(inside(r, ps, 2) && inside(r, pl, 2), "both places in frame");
            for (const p of [ps, pl]) {
                const rr = ray(r.params, r.width, r.height, Math.floor(p.x) + 0.5, Math.floor(p.y) + 0.5);
                const planet = hitSphere(rr), ring = hitRingPlane(rr);
                verify(planet.m < 0.95, "the place is on the disc");
                verify(!(ring.t < planet.t && ring.r > 1.22 && ring.r < 2.32), "the rings do not hide the place");
            }
            const ls = luminance(r.image, Math.floor(ps.x), Math.floor(ps.y)), ll = luminance(r.image, Math.floor(pl.x), Math.floor(pl.y));
            console.log("bodies: rings' shadow " + ls.toFixed(1) + ", lit " + ll.toFixed(1));
            verify(ll > 40, "the lit place is lit: " + ll);
            verify(ls < 0.6 * ll, "the rings' shadow darkens the planet: " + ls + " vs " + ll);
        }

        function test_planetShadowOnRings_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // A ring point at radius 1.8 in the planet's shadow is darker than a lit one at the same radius;
        // both seen beside the planet, the camera 90° from the Sun.
        function test_planetShadowOnRings(data) {
            const t = new Date(ringsOpen).getTime();
            const sun = sunOf("saturn", t);
            const r = render(fixtureProps("saturn", ringsOpen, 25, wrap180(sun.lon + 90)), data.size);
            const basis = Camera.cameraBasis(r.params);
            let shadowed = null, lit = null;
            for (let k = 0; k < 360; ++k) {
                const pointAt = (deg) => ({ x: 1.8 * Math.cos(deg * Math.PI / 180), y: 0, z: 1.8 * Math.sin(deg * Math.PI / 180) });
                const R = pointAt(k);
                // Deep inside or well outside the shadow: the same for ±3°.
                const s0 = inPlanetShadow(R, sun.dir);
                if (inPlanetShadow(pointAt(k - 3), sun.dir) !== s0 || inPlanetShadow(pointAt(k + 3), sun.dir) !== s0)
                    continue;
                const s = project(r, R);
                if (!inside(r, s, 3))
                    continue;
                const rr = ray(r.params, r.width, r.height, Math.floor(s.x) + 0.5, Math.floor(s.y) + 0.5);
                const planet = hitSphere(rr), ring = hitRingPlane(rr);
                // Not covered by the planet, clear of its limb and the halo, on the ring.
                if (planet.m < 1.1 || !(ring.r > 1.6 && ring.r < 2.0))
                    continue;
                const entry = { x: Math.floor(s.x), y: Math.floor(s.y), angle: k };
                if (s0 && !shadowed)
                    shadowed = entry;
                if (!s0 && !lit)
                    lit = entry;
            }
            verify(shadowed && lit, "a shadowed and a lit ring point beside the planet");
            const vs = luminance(r.image, shadowed.x, shadowed.y), vl = luminance(r.image, lit.x, lit.y);
            console.log("bodies: ring in the planet's shadow " + vs.toFixed(1) + " at " + JSON.stringify(shadowed) + ", lit "
                + vl.toFixed(1) + " at " + JSON.stringify(lit) + " (camera " + JSON.stringify(basis.position) + ")");
            verify(vl > 20, "the lit ring shows: " + vl);
            verify(vs < 0.5 * vl, "the planet's shadow darkens the rings: " + vs + " vs " + vl);
        }

        function test_halfTransparentRing_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // The ring over the black background: the half-transparent white strip gives about half the
        // opaque strip's value, so the premultiplied upload is undone exactly once.
        function test_halfTransparentRing(data) {
            const t = new Date(ringsOpen).getTime();
            const sun = sunOf("saturn", t);
            const opaque = render(fixtureProps("saturn", ringsOpen, -25, sun.lon), data.size);
            const half = render(fixtureProps("saturn", ringsOpen, -25, sun.lon, { bodyMapBase: fixture("planets/half/") }), data.size);
            let found = null;
            for (let y = 3; y < opaque.height - 3 && !found; ++y) {
                for (let x = 3; x < opaque.width - 3 && !found; ++x) {
                    const rr = ray(opaque.params, opaque.width, opaque.height, x + 0.5, y + 0.5);
                    const planet = hitSphere(rr), ring = hitRingPlane(rr);
                    if (planet.m > 1.1 && ring.r > 1.5 && ring.r < 2.1 && !inPlanetShadow(add(rr.o, scale(rr.d, ring.t)), sun.dir))
                        found = { x: x, y: y, r: ring.r };
                }
            }
            verify(found, "a ring point over the background");
            const vo = maxChannel(opaque.image, found.x, found.y), vh = maxChannel(half.image, found.x, found.y);
            console.log("bodies: ring over black at " + JSON.stringify(found) + ": opaque " + vo + ", half " + vh);
            verify(vo >= 240, "the opaque ring is white: " + vo);
            verify(vh >= 0.44 * vo && vh <= 0.56 * vo, "the half-transparent ring is about half as bright: " + vh + " vs " + vo);
        }

        function test_ringsHideTheSky_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // Over Saturn's night side at a dark instant, the night sky on draws the stars and the Milky
        // Way around the planet, but every pixel of the disc and of the opaque rings stays as with the
        // night sky off.
        function test_ringsHideTheSky(data) {
            const t = new Date(ringsOpen).getTime();
            const sun = sunOf("saturn", t);
            const camLon = wrap180(sun.lon + 180);
            verify(Sky.exposureAt(-25, camLon, t, "saturn").dark > 0.99, "the view is dark");
            const view = create(fixtureProps("saturn", ringsOpen, -25, camLon), data.size);
            tryVerify(() => view.ready, 30000, "the view did not become ready");
            const off = grabView(view, data.size);
            view.nightSky = true;
            waitSky(view);
            const on = grabView(view, data.size);
            let covered = 0, differing = 0, skyPixels = 0;
            for (let y = 0; y < off.height; ++y) {
                for (let x = 0; x < off.width; ++x) {
                    const rr = ray(off.params, off.width, off.height, x + 0.5, y + 0.5);
                    const planet = hitSphere(rr), ring = hitRingPlane(rr);
                    const onDisc = planet.m < 0.97;
                    const onRing = ring.r > 1.25 && ring.r < 2.29 && (ring.t < planet.t || planet.t === Infinity);
                    const d = Math.max(Math.abs(on.image.red(x, y) - off.image.red(x, y)), Math.abs(on.image.green(x, y) - off.image.green(x, y)),
                        Math.abs(on.image.blue(x, y) - off.image.blue(x, y)));
                    if (onDisc || onRing) {
                        covered += 1;
                        if (d > 1)
                            differing += 1;
                    } else if (planet.m > 1.1 && !(ring.r > 1.2 && ring.r < 2.4) && d > 8) {
                        skyPixels += 1;
                    }
                }
            }
            console.log("bodies: " + covered + " disc and ring pixels, " + differing + " changed by the night sky; "
                + skyPixels + " sky pixels lit around them");
            verify(covered > 1000, "the disc and the rings cover the frame's middle");
            compare(differing, 0, "the night sky shows through the disc or the opaque rings");
            verify(skyPixels > 0, "the night sky is drawn around the planet");
        }

        // --- Only the shown body's maps --------------------------------------------------

        function test_noEarthMapsWithABody() {
            const size = orientations[0];
            const r = render(fixtureProps("mars", "2026-01-15T06:00:00Z", 0, 0, { cloudMode: "bundled" }), size);
            for (const name of ["dayMapImage", "nightMapImage", "normalSpecularImage", "cloudMapImageA", "cloudMapImageB"]) {
                const image = findChild(r.view, name);
                verify(image, name);
                compare(String(image.source), "", name + " holds no source");
                compare(image.status, Image.Null, name + " holds no image");
            }
            verify(!findChild(r.view, "earthEffect").visible);
            compare(findChild(r.view, "cloudLayer").mode, "off");
            const ring = findChild(r.view, "ringMapImage");
            compare(String(ring.source), "", "only Saturn has a ring map");
            compare(ring.status, Image.Null);
        }

        function test_noBodyMapWithTheEarth() {
            const size = orientations[0];
            const r = render({ time: "2026-01-15T06:00:00Z", lat: 20, lon: 10, view: "wholeEarth", dayMap: fixture("grey.png"),
                nightMap: fixture("night-black.png"), normalSpecularMap: fixture("flat.png") }, size);
            verify(findChild(r.view, "earthEffect").visible);
            for (const name of ["bodyMapImage", "ringMapImage"]) {
                const image = findChild(r.view, name);
                compare(String(image.source), "", name + " holds no source");
                compare(image.status, Image.Null, name + " holds no image");
            }
            verify(!findChild(r.view, "bodyEffect").visible);
        }
    }
}
