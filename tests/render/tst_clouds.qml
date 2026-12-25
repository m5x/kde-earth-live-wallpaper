// SPDX-License-Identifier: MIT
// Headless render tests of the globe shader's cloud sampling (shaders/earth.frag "Clouds", docs/renderer.md
// "Filtering") in the assembled EarthView (build/package), in 960×540 and 540×960 frames:
// - a map packed by cloudpack.mjs is drawn as the whole map it was made from: in every band, at the band borders,
//   at 67.5°, at the poles, across ±180° and in the built-in views, for the clouds, their shadow and their cover
//   over the city lights and the glint;
// - the same for a packed map decoded at half its size against the whole map at half its size;
// - towards the poles a packed map fades to grey 232 as docs/renderer.md states;
// - a uniform map gives the same picture enlarged and not enlarged;
// - where the map is enlarged, the clouds follow the cubic B-spline, also across ±180° and at 67.5°, so no texel shows
//   as a step; between 1 and 2 pixels per texel they follow its blend with the bilinear filter, and a map that
//   is not enlarged, the shadow and the cover follow the bilinear filter;
// - a view whose map changes between a whole and a packed one shows the picture of a new view with that map;
// - Qt's JavaScript engine packs a map to the same bytes as Node.
// With a black surface a pixel is affine in the cloud value, so two pictures of the same camera with no and with
// full cover turn a drawn pixel into the value of the cloud layer there (cloudValue()). The expected values
// are computed here from camera.mjs and the map's texels.
// The maps (build/render/fixtures/) are written by tests/render/clouds-fixtures.mjs, which tools/render-test.sh runs.
import QtQuick
import QtTest
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/astronomy.mjs" as Astronomy
import "../../build/package/contents/ui/cloudpack.mjs" as CloudPack

Item {
    id: root

    width: 960
    height: 960

    TestCase {
        name: "Clouds"
        when: windowShown

        readonly property var sizes: [{ name: "landscape", width: 960, height: 540 }, { name: "portrait", width: 540, height: 960 }]
        readonly property real deg: Math.PI / 180
        readonly property real shellRadius: 1.006
        // The fixture maps' size.
        readonly property int mapWidth: 1024
        readonly property int mapHeight: 512
        // The texels of the whole fixture maps, by name (texelsOf()).
        readonly property var maps: ({})

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        // --- Views ------------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/render/fixtures/" + name).toString();
        }

        // A view of the given size and properties, by default with a black surface.
        function create(size, props) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            frameSpy.target = root.Window.window;
            const view = createTemporaryObject(component, root, Object.assign({ width: size.width, height: size.height, motion: "fixed",
                timeScale: 0, cloudMode: "bundled", bundledCloudMap: fixture("clouds-none.png"), dayMap: fixture("night-black.png"),
                nightMap: fixture("night-black.png"), normalSpecularMap: fixture("flat.png"), nightSky: false, solarEclipse: false,
                auroras: false, iss: false }, props));
            verify(view, "EarthView could not be instantiated");
            return view;
        }

        // Waits until the view shows the globe with its cloud map and returns a grab of it.
        function grab(view) {
            const effect = findChild(view, "earthEffect"), clouds = findChild(view, "cloudLayer");
            tryVerify(() => view.ready && clouds.front.status === Image.Ready
                && clouds.front.source.toString() === view.bundledCloudMap.toString(), 60000, "the view did not become ready");
            verify(effect.status !== ShaderEffect.Error, "shader error: " + effect.log);
            for (let i = 0; i < 2; ++i) {
                frameSpy.clear();
                effect.update();
                frameSpy.wait(60000);
            }
            const image = grabImage(view);
            compare(image.width, view.width);
            compare(image.height, view.height);
            return image;
        }

        // Grabs of one camera with each of the named cloud maps, by name, with the camera and the frame.
        // half: with the JPEG maps decoded at half their size, as a view up to zoom 1 shows the 8192x4096 map.
        function pictures(size, props, names, half) {
            const view = create(size, props), r = { width: size.width, height: size.height, params: view.cameraParams };
            for (const name of names) {
                view.bundledCloudMap = fixture(name);
                r[name] = grab(view);
                if (half && name.endsWith(".jpg")) {
                    const front = findChild(view, "cloudLayer").front, w = front.implicitWidth / 2, h = front.implicitHeight / 2;
                    front.sourceSize = Qt.size(w, h);
                    tryVerify(() => front.status === Image.Ready && front.implicitWidth === w, 60000, "decoded at half its size");
                    compare(front.implicitHeight, h);
                    r[name] = grab(view);
                }
            }
            view.destroy();
            return r;
        }

        // The instant on the day given at which the Sun stands over the longitude lon.
        function noonAt(lon, day) {
            const time = Date.parse((day || "2024-03-20") + "T12:00:00Z"), sun = Astronomy.subsolarOfDate(time);
            let hours = (sun.lon - lon) / 15;
            hours -= 24 * Math.round(hours / 24);
            return time + hours * 3600000;
        }

        // The day on which the pole of that latitude's hemisphere is lit best.
        function lightDay(lat) {
            return lat > 50 ? "2024-06-20" : lat < -50 ? "2024-12-21" : "2024-03-20";
        }

        // --- The drawn values -------------------------------------------------------------------

        // The cloud value, 0 to 255, that pixel (x, y) of the picture of that map shows: the pictures with no and
        // with full cover are 0 and 255.
        function cloudValue(r, name, x, y) {
            const none = r["clouds-none.png"], full = r["clouds-full.png"], image = r[name];
            const sum = (i) => i.red(x, y) + i.green(x, y) + i.blue(x, y);
            const from = sum(none), to = sum(full);
            verify(to - from > 300, "the clouds are lit at " + x + ", " + y);
            return 255 * (sum(image) - from) / (to - from);
        }

        function linear(c) {
            return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
        }

        function encoded(l) {
            return l <= 0.0031308 ? 12.92 * l : 1.055 * Math.pow(l, 1 / 2.4) - 0.055;
        }

        // The largest difference between two pictures over all channels: { max, count (pixels that differ), at:
        // the differing pixels }.
        function difference(a, b) {
            const result = { max: 0, at: [] };
            if (a.equals(b))
                return result;
            for (let y = 0; y < a.height; ++y)
                for (let x = 0; x < a.width; ++x) {
                    const d = Math.max(Math.abs(a.red(x, y) - b.red(x, y)), Math.abs(a.green(x, y) - b.green(x, y)),
                        Math.abs(a.blue(x, y) - b.blue(x, y)));
                    if (d > 0)
                        result.at.push({ x: x, y: y, d: d });
                    result.max = Math.max(result.max, d);
                }
            return result;
        }

        // --- The expected values ------------------------------------------------------------------

        // The bytes of a file.
        function bytesOf(url) {
            const request = new XMLHttpRequest();
            request.open("GET", url, false);
            request.responseType = "arraybuffer";
            request.send();
            return new Uint8Array(request.response);
        }

        // The texels of a whole fixture map ("waves", "blocks") and of its first mip level.
        function texelsOf(name) {
            if (maps[name] === undefined) {
                const texels = bytesOf(fixture("clouds-" + name + ".grey"));
                compare(texels.length, mapWidth * mapHeight, name + ".grey");
                const w = mapWidth / 2, h = mapHeight / 2, half = new Float32Array(w * h);
                for (let y = 0; y < h; ++y)
                    for (let x = 0; x < w; ++x) {
                        const at = 2 * y * mapWidth + 2 * x;
                        half[y * w + x] = (texels[at] + texels[at + 1] + texels[at + mapWidth] + texels[at + mapWidth + 1]) / 4;
                    }
                maps[name] = [{ width: mapWidth, height: mapHeight, texels: texels }, { width: w, height: h, texels: half }];
            }
            return maps[name];
        }

        // The unit vector towards the point of the sphere of radius R at the centre of pixel (x, y), or null.
        function pointAt(r, x, y, R) {
            const g = Camera.frameGeometry(r.params, r.width, r.height), b = Camera.cameraBasis(r.params), p = b.position;
            const h = (x + 0.5 - g.centerX) / g.focal, v = -(y + 0.5 - g.centerY) / g.focal;
            const q = { x: b.forward.x + h * b.right.x + v * b.up.x, y: b.forward.y + h * b.right.y + v * b.up.y,
                z: b.forward.z + h * b.right.z + v * b.up.z };
            const l = Math.hypot(q.x, q.y, q.z), along = -(p.x * q.x + p.y * q.y + p.z * q.z) / l;
            const inside = along * along - (p.x * p.x + p.y * p.y + p.z * p.z) + R * R;
            if (inside <= 0 || along <= 0)
                return null;
            const t = (along - Math.sqrt(inside)) / l;
            const P = { x: (p.x + t * q.x) / R, y: (p.y + t * q.y) / R, z: (p.z + t * q.z) / R };
            // The cosine of the angle at which the point is seen.
            P.facing = -(P.x * q.x + P.y * q.y + P.z * q.z) / l;
            return P;
        }

        // Where the map is read at P on the sphere of radius R and how: u and v, the texels per pixel along the longer
        // axis (major), the taps, their axis and their level (docs/renderer.md "Filtering"), from a footprint taken
        // from projectToScreen(). nearJump: a slightly other footprint would take another number of taps.
        function footprint(r, P, R) {
            const cosLat = Math.max(Math.hypot(P.x, P.z), 1e-6), h = 1e-4;
            const e = { x: P.z / cosLat, y: 0, z: -P.x / cosLat };
            const n = { x: -P.y * P.x / cosLat, y: cosLat, z: -P.y * P.z / cosLat };
            const at = (axis, step) => Camera.projectToScreen({ x: R * (P.x + axis.x * step), y: R * (P.y + axis.y * step),
                z: R * (P.z + axis.z * step) }, r.params, r.width, r.height);
            const across = (axis) => {
                const a = at(axis, h), b = at(axis, -h);
                return { x: (a.x - b.x) / (2 * h), y: (a.y - b.y) / (2 * h) };
            };
            const E = across(e), N = across(n), det = E.x * N.y - E.y * N.x;
            // Radians eastwards and northwards per pixel along x and along y, in texels.
            const perEast = mapWidth / (2 * Math.PI) / cosLat * Math.min(1, 4 * cosLat), perNorth = mapHeight / Math.PI;
            const X = { x: N.y / det * perEast, y: E.y / det * perNorth }, Y = { x: -N.x / det * perEast, y: -E.x / det * perNorth };
            const lenX = Math.hypot(X.x, X.y), lenY = Math.hypot(Y.x, Y.y);
            const major = Math.max(lenX, lenY), minor = Math.min(lenX, lenY), stretch = major / minor - 0.25;
            const taps = Math.min(4, Math.max(1, Math.ceil(stretch)));
            return { x: (Math.atan2(-P.z, P.x) / (2 * Math.PI) + 0.5) * mapWidth, y: (0.5 - Math.asin(P.y) / Math.PI) * mapHeight,
                major: major, taps: taps, axis: lenX >= lenY ? X : Y, lod: Math.log2(Math.max(major / taps, minor)),
                nearJump: stretch > 0.95 && stretch < 3.05 && Math.abs(stretch - Math.round(stretch)) < 0.05 };
        }

        // Cubic B-spline and bilinear weights of the texels −1 … 2 around a place f behind texel 0.
        function weights(f, share) {
            const g = 1 - f, spline = [g * g * g / 6, (4 - 6 * f * f + 3 * f * f * f) / 6, (4 - 6 * g * g + 3 * g * g * g) / 6, f * f * f / 6];
            return [0, g, f, 0].map((w, i) => w + (spline[i] - w) * share);
        }

        // The map at (x, y) in texels of level 0, on a level, through the filter with that share of the B-spline; the
        // columns go on over ±180°, the rows end at the poles.
        function filtered(level, x, y, share) {
            const px = x * level.width / mapWidth - 0.5, py = y * level.height / mapHeight - 0.5, i = Math.floor(px), j = Math.floor(py);
            const wx = weights(px - i, share), wy = weights(py - j, share);
            let sum = 0;
            for (let b = 0; b < 4; ++b)
                for (let a = 0; a < 4; ++a)
                    if (wx[a] * wy[b] !== 0)
                        sum += wx[a] * wy[b] * level.texels[Math.min(level.height - 1, Math.max(0, j - 1 + b)) * level.width
                            + (i - 1 + a + level.width) % level.width];
            return sum;
        }

        // The value of the bilinear filter with the footprint's taps, up to level 1.
        function bilinearValue(map, f) {
            let sum = 0;
            for (let t = 0; t < f.taps; ++t) {
                const s = (t + 0.5) / f.taps - 0.5, x = f.x + s * f.axis.x, y = f.y + s * f.axis.y, lod = Math.max(0, f.lod);
                const fine = filtered(map[0], x, y, 0);
                sum += lod === 0 ? fine : fine + (filtered(map[1], x, y, 0) - fine) * lod;
            }
            return sum / f.taps;
        }

        // The share of the B-spline for a footprint.
        function softShare(f) {
            const t = Math.min(1, Math.max(0, -Math.log2(f.major)));
            return t * t * (3 - 2 * t);
        }

        // The value of the cloud layer.
        function shellValue(map, f) {
            return f.major < 1 ? filtered(map[0], f.x, f.y, softShare(f)) : bilinearValue(map, f);
        }

        // --- Packed and whole ------------------------------------------------------------------------

        // most: the largest difference measured, which only the fade and the limb may show. The server's map
        // fades each texel, the shader each sample; at the limb a pixel spans many rows. half: the same for maps decoded at
        // half their size, where it is another one: their bands share 12 rows instead of 24, enough for the filter up to
        // level 2, and the views of a small globe use coarser levels.
        function test_packedEqualsWhole_data() {
            const rows = [];
            const cases = [
                { name: "northern band", props: { view: "wholeEarth", zoom: 5, lat: 45, lon: 20 }, most: 0 },
                { name: "middle band", props: { view: "wholeEarth", zoom: 5, lat: 0, lon: 60 }, most: 0 },
                { name: "southern band", props: { view: "wholeEarth", zoom: 5, lat: -45, lon: 100 }, most: 0 },
                { name: "northern band border", props: { view: "wholeEarth", zoom: 5, lat: 21, lon: -70 }, most: 0 },
                { name: "southern band border", props: { view: "wholeEarth", zoom: 5, lat: -21, lon: 130 }, most: 0 },
                { name: "67.5 north", props: { view: "wholeEarth", zoom: 7, lat: 67.5, lon: 10 }, most: 0 },
                { name: "67.5 south", props: { view: "wholeEarth", zoom: 7, lat: -67.5, lon: 10 }, most: 0 },
                { name: "north pole", props: { view: "wholeEarth", zoom: 5, lat: 89, lon: 10 }, most: 4 },
                { name: "south pole", props: { view: "wholeEarth", zoom: 5, lat: -89, lon: 10 }, most: 4 },
                { name: "dateline", props: { view: "wholeEarth", zoom: 5, lat: 10, lon: 179.5 }, most: 0 },
                { name: "Whole Earth", props: { view: "wholeEarth", lat: 30, lon: 14 }, most: 7, half: 16 },
                { name: "Far Out", props: { view: "farOut", lat: 30, lon: 14 }, most: 8, half: 25 },
                { name: "Close-up", props: { view: "closeUp", lat: 50, lon: 14 }, most: 3 },
                { name: "Horizon", props: { view: "horizon", lat: 50, lon: 14 }, most: 3 }
            ];
            for (const c of cases)
                for (const map of ["waves", "blocks"])
                    for (const size of sizes)
                        rows.push({ tag: c.name + ", " + map + ", " + size.name, props: c.props, most: c.most, half: c.half, map: map, size: size });
            return rows;
        }

        // half: with the maps of twice the size, both decoded at half of it.
        function comparePacked(data, props, half) {
            const name = "clouds-" + data.map + (half ? "-double" : ""), whole = name + ".jpg", packed = name + "-packed.jpg";
            const r = pictures(data.size, props, [whole, packed, "clouds-none.png"], half);
            verify(!r[whole].equals(r["clouds-none.png"]), "the map shows");
            const d = difference(r[whole], r[packed]);
            let inData = 0;
            for (const p of d.at) {
                const P = pointAt(r, p.x, p.y, shellRadius);
                if (P !== null && P.facing > 0.35 && Math.abs(P.y) < Math.sin(65 * deg) && footprint(r, P, shellRadius).lod <= (half ? 2 : 3))
                    inData++;
            }
            console.log(data.tag + ": largest difference " + d.max + " in " + d.at.length + " pixels, " + inData + " of them on the rows with data");
            compare(inData, 0, "pixels that differ within the rows with data");
            verify(d.max <= (half && data.half !== undefined ? data.half : data.most), "the largest difference is " + d.max);
        }

        function test_packedEqualsWhole(data) {
            comparePacked(data, Object.assign({ clockStart: noonAt(data.props.lon, lightDay(data.props.lat)) }, data.props));
        }

        function test_packedEqualsWholeAtHalfSize_data() {
            return test_packedEqualsWhole_data();
        }

        function test_packedEqualsWholeAtHalfSize(data) {
            comparePacked(data, Object.assign({ clockStart: noonAt(data.props.lon, lightDay(data.props.lat)) }, data.props), true);
        }

        // The same with the shadow on a grey day map, the lights of a grey night map and the glint of an ocean all over,
        // the terminator in the frame's middle.
        function test_packedShadowAndCover_data() {
            const rows = [];
            for (const c of [{ name: "close", props: { view: "wholeEarth", zoom: 4, lat: 21, lon: 40 }, most: 0 },
                    { name: "Whole Earth", props: { view: "wholeEarth", lat: -20, lon: 40 }, most: 8 }])
                for (const size of sizes)
                    rows.push({ tag: c.name + ", " + size.name, props: c.props, most: c.most, map: "blocks", size: size });
            return rows;
        }

        function test_packedShadowAndCover(data) {
            comparePacked(data, Object.assign({ clockStart: noonAt(data.props.lon + 88), dayMap: fixture("grey.png"),
                nightMap: fixture("night-grey.png"), normalSpecularMap: fixture("ocean.png") }, data.props));
        }

        // --- The fade -------------------------------------------------------------------------------------

        // A map without clouds within 67.5° shows the fade alone.
        function test_fade_data() {
            const rows = [];
            for (const lat of [72, 80, 82, 88])
                for (const side of [1, -1])
                    for (const size of sizes)
                        rows.push({ tag: side * lat + " " + size.name, lat: side * lat, size: size });
            return rows;
        }

        function test_fade(data) {
            const name = "clouds-black-packed.jpg", lon = 25;
            const r = pictures(data.size, { view: "wholeEarth", zoom: 5, lat: data.lat, lon: lon, clockStart: noonAt(lon, lightDay(data.lat)) },
                [name, "clouds-none.png", "clouds-full.png"]);
            const t = Math.min(1, Math.max(0, (Math.abs(data.lat) - 76.5) / 10.5)), expected = 232 * t * t * (3 - 2 * t);
            const place = Astronomy.latLonToVec(data.lat, lon);
            const s = Camera.projectToScreen({ x: place.x * shellRadius, y: place.y * shellRadius, z: place.z * shellRadius }, r.params, r.width, r.height);
            const drawn = cloudValue(r, name, Math.floor(s.x), Math.floor(s.y));
            console.log(data.tag + ": drawn " + drawn.toFixed(1) + ", expected " + expected.toFixed(1));
            verify(Math.abs(drawn - expected) <= 2, "drawn " + drawn + ", expected " + expected);
        }

        // --- The soft filter --------------------------------------------------------------------------------

        function test_uniformMap_data() {
            return sizes.map(s => ({ tag: s.name, size: s }));
        }

        // The small map is enlarged everywhere, the large one nowhere.
        function test_uniformMap(data) {
            const small = "clouds-uniform-small.png", large = "clouds-uniform-large.png";
            const r = pictures(data.size, { view: "wholeEarth", lat: 40, lon: 14, clockStart: noonAt(40) }, [small, large, "clouds-none.png"]);
            verify(!r[large].equals(r["clouds-none.png"]), "the map shows");
            compare(difference(r[small], r[large]).max, 0);
        }

        // Compares the drawn values with expected(f, P) over the frame, on a grid of the given step. zone(f): the name of the
        // zone a footprint belongs to, or "" for none; the result holds per zone the pixels, the largest and the mean
        // difference and the largest difference between the B-spline and the bilinear filter there.
        function compareValues(r, name, map, step, zone) {
            const zones = {};
            for (let y = 1; y < r.height; y += step)
                for (let x = 1; x < r.width; x += step) {
                    const P = pointAt(r, x, y, shellRadius);
                    if (P === null || P.facing < 0.35 || Math.abs(P.y) > Math.sin(76 * deg))
                        continue;
                    const f = footprint(r, P, shellRadius), key = f.nearJump ? "" : zone(f);
                    if (key === "")
                        continue;
                    const z = zones[key] || (zones[key] = { pixels: 0, max: 0, sum: 0, apart: 0, text: "" });
                    const drawn = cloudValue(r, name, x, y), expected = shellValue(map, f), off = Math.abs(drawn - expected);
                    z.pixels++;
                    z.sum += off;
                    z.apart = Math.max(z.apart, Math.abs(filtered(map[0], f.x, f.y, 1) - filtered(map[0], f.x, f.y, 0)));
                    if (off > z.max) {
                        z.max = off;
                        z.text = "at " + x + ", " + y + " drawn " + drawn.toFixed(1) + ", expected " + expected.toFixed(1) + ", " + f.major.toFixed(3)
                            + " texels per pixel";
                    }
                }
            return zones;
        }

        function zoneText(z) {
            return z.pixels + " pixels, mean " + (z.sum / z.pixels).toFixed(2) + ", largest " + z.max.toFixed(1) + " " + z.text
                + ", the two filters up to " + z.apart.toFixed(0) + " apart";
        }

        // Hard edges enlarged to 8 or more pixels per texel.
        function test_noTexelShows_data() {
            const rows = [];
            for (const c of [{ name: "equator", lat: 3, lon: 40 }, { name: "band border", lat: 21, lon: -70 }, { name: "dateline", lat: -8, lon: 179.8 },
                    { name: "67.5 north", lat: 67.5, lon: 10 }])
                for (const form of ["", "-packed"])
                    for (const size of sizes)
                        rows.push({ tag: c.name + form + ", " + size.name, lat: c.lat, lon: c.lon, form: form, size: size });
            return rows;
        }

        function test_noTexelShows(data) {
            const name = "clouds-blocks" + data.form + ".jpg";
            const r = pictures(data.size, { view: "wholeEarth", zoom: 4, lat: data.lat, lon: data.lon, clockStart: noonAt(data.lon, lightDay(data.lat)) },
                [name, "clouds-none.png", "clouds-full.png"]);
            const zones = compareValues(r, name, texelsOf("blocks"), 7, f => f.major <= 0.125 ? "enlarged" : f.major < 0.5 ? "less enlarged" : "");
            for (const key in zones)
                console.log(data.tag + ", " + key + ": " + zoneText(zones[key]));
            verify(Object.keys(zones).length > 0 && zones["enlarged"].pixels > 500, "the map is enlarged");
            for (const key in zones) {
                verify(zones[key].apart > 50, "hard edges are in view");
                verify(zones[key].max <= 3, zoneText(zones[key]));
            }
        }

        // Whole Earth shows this map at 1 to 2 pixels per texel in the middle and at more than one texel per pixel
        // towards the limb.
        function test_filterRange_data() {
            const rows = [];
            for (const form of ["", "-packed"])
                for (const size of sizes)
                    rows.push({ tag: (form || "whole") + ", " + size.name, form: form, size: size });
            return rows;
        }

        function test_filterRange(data) {
            const name = "clouds-blocks" + data.form + ".jpg";
            const r = pictures(data.size, { view: "wholeEarth", lat: 5, lon: 30, clockStart: noonAt(30) }, [name, "clouds-none.png", "clouds-full.png"]);
            const zones = compareValues(r, name, texelsOf("blocks"), 4,
                f => f.lod > 1 ? "" : f.major >= 1.02 ? "not enlarged" : f.major < 0.98 && f.major > 0.5 ? "between" : "");
            for (const key of ["not enlarged", "between"]) {
                console.log(data.tag + ", " + key + ": " + zoneText(zones[key]));
                verify(zones[key].pixels > 1000 && zones[key].apart > 50, "the zone is in view");
                verify(zones[key].max <= 3, zoneText(zones[key]));
            }
        }

        // The light of the surface under the clouds against the light without clouds, from the pictures with the map
        // and without; alpha: the share of the cloud layer at full cover, grey: its grey, 0 to 1.
        function surfaceShare(r, name, x, y, shell, alpha, grey) {
            const a = shell / 255 * alpha, under = (r[name].green(x, y) / 255 - a * grey) / (1 - a);
            return linear(under) / linear(r["clouds-none.png"].green(x, y) / 255);
        }

        // The shadow by day and the cover over the lights by night keep the bilinear filter where the map is enlarged.
        function test_shadowAndCoverKeepTheirFilter_data() {
            const rows = [];
            for (const night of [false, true])
                for (const form of ["", "-packed"])
                    for (const size of sizes)
                        rows.push({ tag: (night ? "cover" : "shadow") + form + ", " + size.name, night: night, form: form, size: size });
            return rows;
        }

        function test_shadowAndCoverKeepTheirFilter(data) {
            const name = "clouds-blocks" + data.form + ".jpg", lon = 40, map = texelsOf("blocks"), time = noonAt(data.night ? lon + 180 : lon);
            const r = pictures(data.size, { view: "wholeEarth", zoom: 5, lat: 3, lon: lon, clockStart: time,
                dayMap: fixture(data.night ? "night-black.png" : "grey.png"), nightMap: fixture(data.night ? "night-grey.png" : "night-black.png") },
                [name, "clouds-none.png"]);
            const sun = Astronomy.subsolarOfDate(time), S = Astronomy.latLonToVec(sun.lat, sun.lon);
            let count = 0, apart = 0, sum = 0, sumSoft = 0, worst = 0;
            for (let y = 1; y < r.height; y += 5)
                for (let x = 1; x < r.width; x += 5) {
                    const over = pointAt(r, x, y, shellRadius), P = pointAt(r, x, y, 1);
                    if (P === null || P.facing < 0.8)
                        continue;
                    const shell = shellValue(map, footprint(r, over, shellRadius)), f = footprint(r, P, 1);
                    // A thick cloud layer hides the surface.
                    if (shell > 100 || f.nearJump || f.major > 0.5)
                        continue;
                    if (!data.night) {
                        f.x += S.x * 0.0015 * mapWidth;
                        f.y -= S.y * 0.0015 * mapHeight;
                    }
                    const share = data.night ? surfaceShare(r, name, x, y, shell, 0.25, encoded(0.025)) : surfaceShare(r, name, x, y, shell, 0.95, 1);
                    const drawn = 255 * (1 - share) / (data.night ? 0.75 : 0.35);
                    const expected = bilinearValue(map, f), soft = filtered(map[0], f.x, f.y, 1);
                    count++;
                    sum += Math.abs(drawn - expected);
                    sumSoft += Math.abs(drawn - soft);
                    worst = Math.max(worst, Math.abs(drawn - expected));
                    if (Math.abs(expected - soft) > 30)
                        apart++;
                }
            console.log(data.tag + ": " + count + " pixels, mean difference to the bilinear filter " + (sum / count).toFixed(2) + ", largest "
                + worst.toFixed(1) + "; to the B-spline " + (sumSoft / count).toFixed(2) + "; the two more than 30 apart in " + apart);
            verify(count > 1000 && apart > 100, "hard edges are in view");
            // A step of one in a pixel is a larger step in the light under the clouds, most of all in the shadow, which
            // takes at most 0.35 of it.
            verify(worst <= (data.night ? 6 : 20), "the largest difference is " + worst);
        }

        // --- Loading -------------------------------------------------------------------------------------------

        function test_mapChange_data() {
            return sizes.map(s => ({ tag: s.name, size: s }));
        }

        function test_mapChange(data) {
            const names = ["clouds-waves.jpg", "clouds-blocks-packed.jpg", "clouds-blocks.jpg", "clouds-waves-packed.jpg"];
            const props = { view: "closeUp", lat: 50, lon: 14, clockStart: noonAt(14) }, changed = pictures(data.size, props, names);
            for (const name of names) {
                const fresh = pictures(data.size, Object.assign({ bundledCloudMap: fixture(name) }, props), [name]);
                verify(changed[name].equals(fresh[name]), name + " after a change");
            }
        }

        // Without a cloud map every uniform is finite.
        function test_noMap() {
            const view = create(sizes[0], { cloudMode: "off", view: "wholeEarth", lat: 0, lon: 0, clockStart: noonAt(0) });
            tryVerify(() => view.ready, 60000, "the view did not become ready");
            const effect = findChild(view, "earthEffect"), p = effect.cloudPack, t = effect.cloudTexSize;
            for (const v of [p.x, p.y, p.z, p.w, t.x, t.y])
                verify(Number.isFinite(v), "cloudPack " + p + ", cloudTexSize " + t);
            verify(p.y > 0 && p.z > 0 && t.x > 0 && t.y > 0, "cloudPack " + p + ", cloudTexSize " + t);
        }

        function test_packedByQt_data() {
            return [{ tag: "waves" }, { tag: "blocks" }];
        }

        function test_packedByQt(data) {
            const packed = CloudPack.packCloudMap(bytesOf(fixture("clouds-" + data.tag + ".jpg")));
            compare(packed.reason, undefined);
            compare(packed.width, mapWidth);
            compare(packed.height, 144);
            const byNode = bytesOf(fixture("clouds-" + data.tag + "-packed.jpg"));
            compare(packed.bytes.length, byNode.length);
            let different = 0;
            for (let i = 0; i < byNode.length; ++i)
                if (packed.bytes[i] !== byNode[i])
                    different++;
            compare(different, 0, "bytes that differ");
        }
    }
}
