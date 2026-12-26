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
//   shown body's maps held (no Earth map with a body, no body map with the Earth);
// - the motion "As seen from the Earth" (fromEarth): a reference of the Moon at its first quarter of
//   January 2026, the camera over the sub-Earth point with the light-time (bodylook.mjs
//   bodyStateForMotion), and with the grey fixture map the half phase (lit towards the Sun, dark
//   away from it);
// - near inferior conjunction as seen from the Earth (bodylook.mjs nightAmbient, upstream's frame()):
//   a reference of Venus at its October 2026 inferior conjunction, the body shader's ambient raised
//   by 0.012 per channel for Venus and Mercury and not in another motion or for the Moon, and with
//   the grey fixture map Venus's night side raised to the shader's night term against the same view
//   in the motion "fixed", the Moon around new Moon unchanged;
// - the band flow (shaders/body.frag, bandAnimation): references of Jupiter in Close-up over the
//   Great Red Spot at two instants a quarter cycle apart that differ in the flow, the same two
//   instants equal with the band animation off, the vortex at the Great Red Spot and not at its
//   mirror point north of the equator (a checkerboard fixture map in fixtures/planets-checker/),
//   and Mars unchanged by the switch;
// - the body map read with its own filtering also when the body shader's ring sampler last read the
//   same map with another one.
// Every view has cloud mode "off" (or "bundled" where a cloud map must be released) and the night sky
// off unless a case turns it on.
import QtQuick
import QtTest
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/astronomy.mjs" as Astronomy
import "../../build/package/contents/ui/bodylook.mjs" as BodyLook
import "../../build/package/contents/ui/sky.mjs" as Sky
import "../../build/package/contents/ui/pacing.mjs" as Pacing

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
                view: "wholeEarth", bandAnimation: false }, data.size);
            compare(r.view.shownBody, data.body);
            verify(findChild(r.view, "bodyEffect").visible);
            compare(findChild(r.view, "bodyEffect").flowAmt, 0, "with the band animation off the bands stand still");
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

        // --- As seen from the Earth ------------------------------------------------------------

        // The January 2026 first quarter: the hour of that month where the angle between the Moon's
        // Sun and its sub-Earth point (with the light-time) is closest to 90° while it decreases.
        readonly property string firstQuarter: "2026-01-26T05:00:00Z"

        // The scheduler shows the instant time (ISO text; the first quarter when omitted) in the motion
        // fromEarth, its camera over the body's sub-Earth point with the light-time; returns that state.
        function checkFromEarthCamera(r, body, time) {
            const scheduler = findChild(r.view, "redrawScheduler");
            compare(scheduler.effectiveMotion, "fromEarth");
            const state = BodyLook.bodyStateForMotion(body, "fromEarth", scheduler.timeMs);
            compare(scheduler.timeMs, new Date(time === undefined ? firstQuarter : time).getTime());
            compare(scheduler.targetCamera.lat, Pacing.cameraLatAt({ motion: "fromEarth", placeLat: 0, subEarthLat: state.earth.lat }));
            compare(scheduler.targetCamera.lon, Pacing.cameraLonAt({ motion: "fromEarth", placeLon: 0, timeMs: scheduler.timeMs,
                orbitOriginMs: 0, orbitBaseLon: 0, speed: 0, subsolarLon: 0, sunOffset: 0, subEarthLon: state.earth.lon }));
            return state;
        }

        function test_fromEarthReference_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // The reference: the Moon as seen from the Earth at its first quarter, the shipped map.
        function test_fromEarthReference(data) {
            const state = bodyStateAtFirstQuarter();
            verify(Math.abs(phaseAngle(state) - 90) < 0.5, "a half phase: " + phaseAngle(state));
            const r = render({ body: "moon", time: firstQuarter, motion: "fromEarth", lat: 40, lon: 100, view: "wholeEarth" }, data.size);
            compare(r.view.shownBody, "moon");
            checkFromEarthCamera(r, "moon");
            r.image.save(localPath("../../build/render/body-moon-fromearth-" + data.tag + ".png"));
        }

        function bodyStateAtFirstQuarter() {
            return BodyLook.bodyStateForMotion("moon", "fromEarth", new Date(firstQuarter).getTime());
        }

        function phaseAngle(state) {
            return Math.acos(dot(Astronomy.latLonToVec(state.sun.lat, state.sun.lon),
                Astronomy.latLonToVec(state.earth.lat, state.earth.lon))) * 180 / Math.PI;
        }

        function test_fromEarthHalfPhase_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // With the grey fixture map: half a radius from the disc's centre towards the Sun's projected
        // direction is lit, the opposite point dark.
        function test_fromEarthHalfPhase(data) {
            const r = render(fixtureProps("moon", firstQuarter, 40, 100, { motion: "fromEarth", view: "wholeEarth" }), data.size);
            const state = checkFromEarthCamera(r, "moon");
            const sun = Astronomy.latLonToVec(state.sun.lat, state.sun.lon);
            const n = norm(Camera.cameraBasis(r.params).position);
            const u = norm(sub(sun, scale(n, dot(sun, n))));
            const towards = add(scale(n, Math.cos(Math.PI / 6)), scale(u, 0.5));
            const away = sub(scale(n, Math.cos(Math.PI / 6)), scale(u, 0.5));
            const lit = project(r, towards), dark = project(r, away);
            verify(inside(r, lit, 2) && inside(r, dark, 2), "both points in frame");
            const values = { lit: luminance(r.image, Math.floor(lit.x), Math.floor(lit.y)),
                dark: luminance(r.image, Math.floor(dark.x), Math.floor(dark.y)) };
            console.log("bodies: the Moon as seen from the Earth at its first quarter " + JSON.stringify(values));
            verify(values.lit > 60, "lit towards the Sun: " + values.lit);
            verify(values.dark < 25, "dark away from it: " + values.dark);
        }

        // --- Near inferior conjunction -------------------------------------------------------

        // Venus's 2026 inferior conjunction: the hour of 2025–2026 where the least of its disc is lit
        // as seen from the Earth (bodylook.mjs litFromEarth, about 0.6 %); Mercury's 2026 November
        // one (about 0.01 %); a January 2026 new Moon (about 0.1 %).
        readonly property string venusConjunction: "2026-10-24T14:00:00Z"
        readonly property string mercuryConjunction: "2026-11-04T15:00:00Z"
        readonly property string newMoon: "2026-01-18T18:00:00Z"

        function srgbToLinear(c) {
            return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
        }

        function linearToSrgb(c) {
            c = Math.min(Math.max(c, 0), 1);
            return c <= 0.0031308 ? c * 12.92 : 1.055 * Math.pow(c, 1 / 2.4) - 0.055;
        }

        // The colour of the surface point nearest the camera: { red, green, blue, luminance, mu0 },
        // mu0 the cosine of the Sun's height there (sun: the body's Sun, a unit vector).
        function nearestPoint(r, sun) {
            const n = norm(Camera.cameraBasis(r.params).position);
            const s = project(r, n);
            verify(inside(r, s, 2), "the nearest point in frame");
            const x = Math.floor(s.x), y = Math.floor(s.y);
            return { red: r.image.red(x, y), green: r.image.green(x, y), blue: r.image.blue(x, y),
                luminance: luminance(r.image, x, y), mu0: dot(n, sun) };
        }

        function test_inferiorConjunctionReference_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // The reference: Venus as seen from the Earth at inferior conjunction, the shipped map; its
        // night side raised (upstream's frame()), the thin lit edge and the halo towards the Sun.
        function test_inferiorConjunctionReference(data) {
            const r = render({ body: "venus", time: venusConjunction, motion: "fromEarth", view: "wholeEarth" }, data.size);
            compare(r.view.shownBody, "venus");
            const state = checkFromEarthCamera(r, "venus", venusConjunction);
            const lit = BodyLook.litFromEarth("venus", "fromEarth", state);
            verify(lit < 0.06, "Venus shows its night side: lit " + lit);
            r.image.save(localPath("../../build/render/body-venus-inferior-conjunction-" + data.tag + ".png"));
        }

        function test_nightSideAmbient_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // The body shader's ambient: raised by 0.012 per channel for Venus and Mercury as seen from the
        // Earth at inferior conjunction; the look's for Venus in another motion and for the Moon.
        function test_nightSideAmbient(data) {
            const cases = [
                { body: "venus", time: venusConjunction, motion: "fromEarth", boost: 0.012 },
                { body: "mercury", time: mercuryConjunction, motion: "fromEarth", boost: 0.012 },
                { body: "venus", time: venusConjunction, motion: "fixed", boost: 0 },
                { body: "moon", time: newMoon, motion: "fromEarth", boost: 0 }
            ];
            for (const c of cases) {
                const r = render(fixtureProps(c.body, c.time, 0, 0, { motion: c.motion, view: "wholeEarth" }), data.size);
                const look = BodyLook.bodyLook(c.body).ambient;
                const ambient = findChild(r.view, "bodyEffect").ambient;
                const what = c.body + " " + c.motion + ": " + ambient;
                fuzzyCompare(ambient.x, look[0] + c.boost, 1e-6, what);
                fuzzyCompare(ambient.y, look[1] + c.boost, 1e-6, what);
                fuzzyCompare(ambient.z, look[2] + c.boost, 1e-6, what);
                r.view.visible = false;
                r.view.destroy();
            }
        }

        function test_nightSideRaised_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // The symptom, with the grey fixture map: Venus at inferior conjunction as seen from the Earth
        // against Venus in the motion "fixed" over the same sub-Earth point (geometric, no raise). At
        // the surface point nearest the camera the raised night side matches the shader's night term
        // (#808080 decoded × (ambient + 0.012) · 2.5, encoded), the plain one stays black.
        function test_nightSideRaised(data) {
            const t = new Date(venusConjunction).getTime();
            const raised = render(fixtureProps("venus", venusConjunction, 0, 0, { motion: "fromEarth", view: "wholeEarth" }), data.size);
            const state = checkFromEarthCamera(raised, "venus", venusConjunction);
            const a = nearestPoint(raised, Astronomy.latLonToVec(state.sun.lat, state.sun.lon));
            raised.view.visible = false;
            raised.view.destroy();
            const geometric = Astronomy.bodyState("venus", t);
            const plain = render(fixtureProps("venus", venusConjunction, geometric.earth.lat, geometric.earth.lon,
                { motion: "fixed", view: "wholeEarth" }), data.size);
            const n = norm(Camera.cameraBasis(plain.params).position);
            verify(dot(n, Astronomy.latLonToVec(geometric.earth.lat, geometric.earth.lon)) > 0.9999, "the camera over the sub-Earth point");
            const b = nearestPoint(plain, Astronomy.latLonToVec(geometric.sun.lat, geometric.sun.lon));
            verify(a.mu0 < -0.9 && b.mu0 < -0.9, "the night side: mu0 " + a.mu0 + ", " + b.mu0);
            const grey = srgbToLinear(128 / 255), look = BodyLook.bodyLook("venus").ambient;
            const channel = (i) => 255 * linearToSrgb(grey * (look[i] + 0.012) * 2.5);
            const expected = 0.2126 * channel(0) + 0.7152 * channel(1) + 0.0722 * channel(2);
            console.log("bodies: night side near inferior conjunction " + JSON.stringify({ raised: a.luminance,
                plain: b.luminance, expected: expected }));
            verify(b.luminance <= 3, "without the raise the night side is black: " + b.luminance);
            verify(a.luminance >= b.luminance + 12, "the raised night side is visible: " + a.luminance + " vs " + b.luminance);
            verify(Math.abs(a.luminance - expected) <= 3, "the raised night side is the shader's: " + a.luminance + " vs " + expected);
        }

        function test_newMoonNotRaised_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // The Moon around new Moon as seen from the Earth keeps its own night-side ambient: the same
        // blue as in the motion "fixed" over its geometric sub-Earth point.
        function test_newMoonNotRaised(data) {
            const t = new Date(newMoon).getTime();
            const fromEarth = render(fixtureProps("moon", newMoon, 0, 0, { motion: "fromEarth", view: "wholeEarth" }), data.size);
            const state = checkFromEarthCamera(fromEarth, "moon", newMoon);
            verify(BodyLook.litFromEarth("moon", "fromEarth", state) < 0.06, "the Moon shows its night side");
            const a = nearestPoint(fromEarth, Astronomy.latLonToVec(state.sun.lat, state.sun.lon));
            fromEarth.view.visible = false;
            fromEarth.view.destroy();
            const geometric = Astronomy.bodyState("moon", t);
            const fixed = render(fixtureProps("moon", newMoon, geometric.earth.lat, geometric.earth.lon,
                { motion: "fixed", view: "wholeEarth" }), data.size);
            const b = nearestPoint(fixed, Astronomy.latLonToVec(geometric.sun.lat, geometric.sun.lon));
            console.log("bodies: the Moon's night side around new Moon " + JSON.stringify({ fromEarth: a.blue, fixed: b.blue }));
            verify(a.mu0 < -0.9 && b.mu0 < -0.9, "the night side: mu0 " + a.mu0 + ", " + b.mu0);
            verify(Math.abs(a.blue - b.blue) <= 1, "the Moon is not raised: blue " + a.blue + " vs " + b.blue);
        }

        // --- The band flow -------------------------------------------------------------------

        // Phase 0.125 of the 24 s cycle (bodylook.mjs BAND_CYCLE_MS; 12:00:00 UTC is a cycle's start)
        // and a quarter cycle later, phase 0.375: the cross-faded taps (shaders/body.frag albedoAt)
        // weigh the map shifted by +0.125 and by −0.125 of the flow most. At phases 0 and 0.5 the
        // weighted tap is unshifted, so a pair starting at a cycle's start differs only in the blur.
        readonly property string bandsA: "2026-01-15T12:00:03Z"
        readonly property string bandsB: "2026-01-15T12:00:09Z"

        // Per-pixel comparison of two grabs of the same size: { maxDiff, count (pixels with a channel
        // difference of at least threshold), mean (mean absolute channel difference) } over the pixels
        // within radius of centre (all pixels without a centre).
        function compareImages(a, b, threshold, centre, radius) {
            let maxDiff = 0, count = 0, sum = 0, n = 0;
            for (let y = 0; y < a.height; ++y) {
                for (let x = 0; x < a.width; ++x) {
                    if (centre && Math.hypot(x + 0.5 - centre.x, y + 0.5 - centre.y) > radius)
                        continue;
                    const d = Math.max(Math.abs(a.red(x, y) - b.red(x, y)), Math.abs(a.green(x, y) - b.green(x, y)),
                        Math.abs(a.blue(x, y) - b.blue(x, y)));
                    maxDiff = Math.max(maxDiff, d);
                    if (d >= threshold)
                        ++count;
                    sum += (Math.abs(a.red(x, y) - b.red(x, y)) + Math.abs(a.green(x, y) - b.green(x, y))
                        + Math.abs(a.blue(x, y) - b.blue(x, y))) / 3;
                    ++n;
                }
            }
            return { maxDiff: maxDiff, count: count, mean: n > 0 ? sum / n : 0, pixels: n };
        }

        function bandProps(time, bandAnimation) {
            return { body: "jupiter", time: time, motion: "fixed", view: "closeUp", lat: -20, lon: -47, bandAnimation: bandAnimation };
        }

        function test_bandReferences_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // Jupiter in Close-up over the Great Red Spot with the band animation, a quarter cycle apart:
        // the two references differ in the flow; with the animation off the same instants are equal
        // but for the terminator's 0.06° in 6 s.
        function test_bandReferences(data) {
            const a = render(bandProps(bandsA, true), data.size);
            const effect = findChild(a.view, "bodyEffect");
            compare(effect.flowAmt, BodyLook.BODY_LOOK.jupiter.flow.amount);
            compare(effect.flowTime, Pacing.bandPhase(new Date(bandsA).getTime()));
            a.image.save(localPath("../../build/render/body-jupiter-bands-a-" + data.tag + ".png"));
            const b = render(bandProps(bandsB, true), data.size);
            compare(findChild(b.view, "bodyEffect").flowTime, Pacing.bandPhase(new Date(bandsB).getTime()));
            b.image.save(localPath("../../build/render/body-jupiter-bands-b-" + data.tag + ".png"));
            const on = compareImages(a.image, b.image, bandsThreshold);
            const offA = render(bandProps(bandsA, false), data.size), offB = render(bandProps(bandsB, false), data.size);
            compare(findChild(offA.view, "bodyEffect").flowAmt, 0);
            const off = compareImages(offA.image, offB.image, bandsThreshold);
            console.log("bodies: bands a/b " + data.tag + ": on " + JSON.stringify(on) + ", off " + JSON.stringify(off));
            verify(on.count >= bandsMinDiffering[data.tag], "the flow moves the bands: " + on.count + " pixels differ by "
                + bandsThreshold + " or more");
            verify(off.maxDiff <= 2, "the bands stand still with the animation off: " + off.maxDiff);
        }

        // A channel difference the flow makes and the still bands do not (at most 1 between the two
        // instants with the animation off): over a quarter cycle the bands move by a quarter of their
        // flow, about 2 px in Close-up at these sizes, on a smooth map.
        readonly property int bandsThreshold: 3
        // Half the pixels measured to differ by bandsThreshold or more between the two band references.
        readonly property var bandsMinDiffering: ({ landscape: 75, portrait: 680 })

        // The zoom of the vortex views: from 0.62 in steps of 0.05 until the vortex's radius (0.035 of
        // the map's height, 6.3° of arc) spans at least 8 px.
        function vortexZoom(size) {
            const vortexRad = BodyLook.BODY_LOOK.jupiter.flow.vortex[2] * Math.PI;
            let zoom = 0.62;
            while (Pacing.pixelRadius({ zoom: zoom * BodyLook.fit("jupiter"), pitch: 0, pixelWidth: size.width,
                pixelHeight: size.height }) * vortexRad < 8)
                zoom += 0.05;
            return zoom;
        }

        // Jupiter with the checkerboard map in Whole Earth at the zoom, the camera at (0, −47), the
        // band animation on, at the instant (ISO text).
        function vortexProps(time, zoom) {
            return { body: "jupiter", time: time, motion: "fixed", view: "wholeEarth", zoom: zoom, lat: 0, lon: -47,
                bandAnimation: true, bodyMapBase: fixture("planets-checker/") };
        }

        function test_vortexAtTheGreatRedSpot_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // The checkerboard map, Whole Earth zoomed so that the vortex's radius (0.035 of the map's
        // height, 6.3° of arc) spans at least 8 px, the camera at (0, −47) and the Sun overhead near
        // longitude −47, so that the Great Red Spot (−20, −47) and its mirror point (20, −47) are both
        // on the lit disc: between two instants a quarter cycle apart the vortex region changes more
        // than twice as much as the mirror point's.
        function test_vortexAtTheGreatRedSpot(data) {
            const t = "2026-01-15T12:43:00Z", t2 = "2026-01-15T12:43:06Z";
            const vortexRad = BodyLook.BODY_LOOK.jupiter.flow.vortex[2] * Math.PI;
            const zoom = vortexZoom(data.size);
            const a = render(vortexProps(t, zoom), data.size), b = render(vortexProps(t2, zoom), data.size);
            const sun = sunOf("jupiter", new Date(t).getTime());
            const spot = Astronomy.latLonToVec(-20, -47), mirror = Astronomy.latLonToVec(20, -47);
            verify(dot(spot, sun.dir) > 0.5 && dot(mirror, sun.dir) > 0.5, "both points are lit");
            const ps = project(a, spot), pm = project(a, mirror);
            verify(inside(a, ps, 2) && inside(a, pm, 2), "both points in frame");
            const radius = Pacing.pixelRadius({ zoom: a.params.zoom, pitch: a.params.pitch, pixelWidth: data.size.width,
                pixelHeight: data.size.height }) * vortexRad;
            verify(radius >= 8, "the vortex spans " + radius + " px");
            const atSpot = compareImages(a.image, b.image, 8, ps, radius);
            const atMirror = compareImages(a.image, b.image, 8, pm, radius);
            console.log("bodies: vortex " + data.tag + ": zoom " + zoom.toFixed(2) + ", radius " + radius.toFixed(1) + " px, at the spot "
                + JSON.stringify(atSpot) + ", at the mirror point " + JSON.stringify(atMirror));
            verify(atSpot.mean > 2 * atMirror.mean, "the vortex turns at the Great Red Spot: " + atSpot.mean + " vs " + atMirror.mean);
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

        function test_mapFilteringAfterAnotherUse_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // The body map is read with its own filtering also when the body shader's ring sampler last
        // read the same map with another one: the vortex view at 12:43 UTC grabs the same picture
        // before and after a frame of a ShaderEffect with shaders/body.frag that reads the
        // checkerboard map unfiltered in its ring sampler. (Qt Quick shares one texture per loaded
        // map, and OpenGL keeps the sampling with the texture, so a sampler bound to the same texture
        // as the body sampler sets the sampling of both.)
        function test_mapFilteringAfterAnotherUse(data) {
            const t = "2026-01-15T12:43:00Z";
            const zoom = vortexZoom(data.size);
            const before = render(vortexProps(t, zoom), data.size);
            before.view.visible = false;
            const effect = createTemporaryObject(unfilteredRingEffect, root, { width: 64, height: 64,
                other: fixture("planets/jupiter.jpg"), source: fixture("planets-checker/jupiter.jpg") });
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
            const after = render(vortexProps(t, zoom), data.size);
            const diff = compareImages(before.image, after.image, 1);
            console.log("bodies: map filtering after another use " + data.tag + ": " + JSON.stringify(diff));
            compare(diff.maxDiff, 0, "the view drew the map with another filtering");
        }

        function test_bandsOnlyForJupiterAndSaturn_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // Mars ignores the switch: the same picture with the band animation on and off.
        function test_bandsOnlyForJupiterAndSaturn(data) {
            const props = (on) => ({ body: "mars", time: bandsA, motion: "fixed", view: "wholeEarth", lat: -13.9, lon: -59.2, bandAnimation: on });
            const on = render(props(true), data.size);
            compare(findChild(on.view, "bodyEffect").flowAmt, 0, "no flow on Mars");
            const off = render(props(false), data.size);
            compare(compareImages(on.image, off.image, 1).maxDiff, 0, "Mars is unchanged by the switch");
        }

        function test_noEarthMapsWithABody() {
            const size = orientations[0];
            const r = render(fixtureProps("mars", "2026-01-15T06:00:00Z", 0, 0, { cloudMode: "bundled" }), size);
            for (const name of ["dayMapImage", "nightMapImage", "normalSpecularImage", "coarseReliefImage", "cloudMapImageA", "cloudMapImageB"]) {
                const image = findChild(r.view, name);
                verify(image, name);
                compare(String(image.source), "", name + " holds no source");
                compare(image.status, Image.Null, name + " holds no image");
            }
            verify(!findChild(r.view, "earthEffect").visible);
            compare(findChild(r.view, "cloudLayer").effectiveMode, "off");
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
