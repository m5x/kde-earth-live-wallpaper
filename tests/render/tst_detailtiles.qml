// SPDX-License-Identifier: MIT
// Headless render tests of the detail window of the assembled EarthView (build/package): the 2×2 tiles drawn
// over the 8K maps in close views (docs/renderer.md "The detail window"), on generated tile folders of 264×264
// texels a tile (tests/render/detail-fixtures.mjs) in frames of 320×180 and 180×320:
// - placement: inside the window every pixel whose tile has full weight shows that tile's own colour, outside
//   it every pixel is exactly the base picture's; by day and at night, at ±180° and at both poles;
// - scale and gutters: tiles and a base map of one pattern look alike, also across the tiles' borders, ±180°
//   and beside a pole; edges: tiles and a base map of one grey look the same everywhere;
// - the blend over 4.8° at the window's open edges and none towards a pole; the weight of the texels per pixel;
// - under the tiles 15 % of the relief;
// - the Sun's glint on tiles and a relief and water map that hold the same water looks as over the base map of the same
//   colour: on water of any colour; none without water; half of it with one half; none on ice and snow as bright as in
//   the Sun, whatever the water says; on blue ground also with only a little water; a blue coast where the tiles draw it;
//   a snowy coast without a dark line; a coast and a river across the window's edges without a step; with the city lights at
//   dusk;
// - where tiles and map hold different water, the tiles' counts by the night tiles' weight;
// - the shipped small relief picture, which stands in for the fine one beside tiles, at 1, 2, 4 and more than 64 of its
//   texels a pixel;
// - a missing, an incomplete and a damaged folder end with the fine relief picture and the base picture, with no, one and
//   one warning;
// - no tiles, and no file requested, at zoom 1.5, for another body, the Sun, the Earth & Moon view and the ISS
//   views;
// - reference cases of 960×540 and 540×960 pixels over the shipped maps.
// Each pixel's place and texels per pixel are computed here from camera.mjs. pixelWidth and pixelHeight are
// those of a 4K screen, so a small view chooses its window as one does. The shading is affine in the day
// map's light to the power 1.12, so grabs with an all-black and an all-white day map turn an expected light into a
// pixel (shaded()). Every view has clouds, night sky and eclipses off.
import QtQuick
import QtTest
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/astronomy.mjs" as Astronomy
import "../../build/package/contents/ui/issorbit.mjs" as OrbitAgent
import "../node/fixtures/iss-reference.mjs" as Reference

Item {
    id: root

    width: 960
    height: 960

    TestCase {
        id: testCase

        name: "DetailTiles"
        when: windowShown

        readonly property var landscape: ({ name: "landscape", width: 320, height: 180, screen: [3840, 2160] })
        readonly property var portrait: ({ name: "portrait", width: 180, height: 320, screen: [2160, 3840] })
        readonly property var medium: [{ name: "landscape", width: 960, height: 540, screen: [3840, 2160] },
            { name: "portrait", width: 540, height: 960, screen: [2160, 3840] }]
        // The fixture tiles' texels round the globe, without their gutters.
        readonly property int dayTexels: 6 * 256
        readonly property int nightTexels: 6 * 258
        readonly property string equinox: "2026-03-20T12:00:00Z"
        readonly property string june: "2026-06-21T12:00:00Z"
        readonly property string december: "2026-12-21T12:00:00Z"

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        function init() {
            // Any warning but the one of KI18n's library, which this harness loads late
            // (docs/development.md "Settings page").
            failOnWarning(/^(?!QObject::installEventFilter)/);
        }

        function initTestCase() {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
        }

        function cleanupTestCase() {
            compare(JSON.stringify(OrbitAgent.sharedAgent.requestLog), "[]", "an orbit was requested");
        }

        // --- Helpers ------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/render/fixtures/" + name).toString();
        }

        function detail(name) {
            return fixture("detail/" + name);
        }

        function localPath(relative) {
            return decodeURIComponent(Qt.resolvedUrl(relative).toString().replace(/^file:\/\//, ""));
        }

        // The instant on the day of date at which the Sun stands over the longitude lon.
        function sunOver(date, lon) {
            const noon = Date.parse(date), offset = Astronomy.subsolarOfDate(noon).lon - lon;
            return noon + (((offset + 180) % 360 + 360) % 360 - 180) * 240000;
        }

        function tileLayer(view) {
            return findChild(view, "detailTiles");
        }

        // A view on the uniform maps, without tiles unless props switch them on.
        function create(size, props) {
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            frameSpy.target = root.Window.window;
            const view = createTemporaryObject(component, root, Object.assign({ width: size.width, height: size.height,
                pixelWidth: size.screen[0], pixelHeight: size.screen[1], motion: "fixed", timeScale: 0, cloudMode: "off",
                nightSky: false, solarEclipse: false, lunarEclipse: false, dayMap: fixture("night-black.png"),
                nightMap: fixture("night-black.png"), normalSpecularMap: fixture("flat.png") }, props));
            verify(view, "EarthView could not be instantiated");
            return view;
        }

        // The relief picture that the view is to be drawn with: the small one beside tiles, else the fine one. The tests give
        // one map for both.
        function reliefShown(view) {
            const small = view.detailShown, image = findChild(view, small ? "coarseReliefImage" : "normalSpecularImage");
            return image.status === Image.Ready && image.source.toString() === (small ? view.coarseReliefMap : view.normalSpecularMap).toString()
                && findChild(view, "earthEffect").normalSpecularMap === image;
        }

        // Sets props on the view, waits until it shows its maps and returns a grab of it.
        function grab(view, props) {
            for (const key in props || {})
                view[key] = props[key];
            const loaded = (name, map) => findChild(view, name).status === Image.Ready && findChild(view, name).source.toString() === map.toString();
            tryVerify(() => view.ready && (view.effectiveBody !== "earth" || loaded("dayMapImage", view.dayMap)
                && loaded("nightMapImage", view.nightMap) && reliefShown(view)), 30000, "the view is not ready");
            const effect = findChild(view, "earthEffect");
            verify(effect.status !== ShaderEffect.Error, "shader error: " + effect.log);
            for (let i = 0; i < 2; ++i) {
                frameSpy.clear();
                view.boost(0);
                root.Window.window.update();
                frameSpy.wait(30000);
            }
            return grabImage(view);
        }

        // The same with the tiles of a fixture folder shown.
        function grabTiles(view, folder, props) {
            view.detailTileBase = detail(folder + "/");
            view.detailTiles = true;
            tryVerify(() => view.detailShown, 30000, "the tiles are not shown");
            return grab(view, props);
        }

        function rgb(image, x, y) {
            return [image.red(x, y), image.green(x, y), image.blue(x, y)];
        }

        function linear(byte) {
            const c = byte / 255;
            return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
        }

        function encoded(l) {
            const c = Math.max(0, Math.min(1, l));
            return 255 * (c <= 0.0031308 ? 12.92 * c : 1.055 * Math.pow(c, 1 / 2.4) - 0.055);
        }

        function smoothstep(a, b, x) {
            const t = Math.max(0, Math.min(1, (x - a) / (b - a)));
            return t * t * (3 - 2 * t);
        }

        function off(drawn, expected) {
            return Math.max(...drawn.map((v, c) => Math.abs(v - expected[c])));
        }

        function largestDifference(a, b) {
            let largest = 0;
            for (let y = 0; y < a.height; ++y)
                for (let x = 0; x < a.width; ++x)
                    if (a.pixel(x, y) !== b.pixel(x, y))
                        largest = Math.max(largest, off(rgb(a, x, y), rgb(b, x, y)));
            return largest;
        }

        function verifySame(a, b, message) {
            compare(largestDifference(a, b), 0, message);
        }

        // The pixel that a day map of the given light shows, from grabs with an all-black and an all-white map.
        function shaded(black, white, x, y, light) {
            const b = rgb(black, x, y).map(linear), w = rgb(white, x, y).map(linear);
            return light.map((l, c) => encoded(b[c] + (w[c] - b[c]) * Math.pow(l, 1.12)));
        }

        // The pixel on the dark side of a day map and a night map of the given light (docs/renderer.md "Shading").
        function shadedNight(day, night) {
            const pass = smoothstep(0.12, 0.45, 0.3 * night[0] + 0.5 * night[1] + 0.2 * night[2]) * 2.2;
            return [1, 0.8, 0.5].map((tint, c) => encoded(Math.pow(day[c], 1.12) * 0.92 * 0.012 + night[c] * pass * tint));
        }

        // The ground under the centres of the view's pixels: for one pixel { lat, lon, N, facing (the cosine of the
        // angle to the camera), texels (per pixel, after the taps, of a map one texel wide) }, or null where the
        // ray misses the Earth or the number of taps changes nearby.
        function groundOf(view) {
            const p = view.cameraParams, g = Camera.frameGeometry(p, view.width, view.height), b = Camera.cameraBasis(p), o = b.position;
            const outside = o.x * o.x + o.y * o.y + o.z * o.z - 1;
            const hit = (px, py) => {
                const h = (px - g.centerX) / g.focal, v = (g.centerY - py) / g.focal;
                const q = { x: b.forward.x + h * b.right.x + v * b.up.x, y: b.forward.y + h * b.right.y + v * b.up.y, z: b.forward.z + h * b.right.z + v * b.up.z };
                const l = Math.hypot(q.x, q.y, q.z), along = -(o.x * q.x + o.y * q.y + o.z * q.z) / l, disc = along * along - outside;
                if (along <= 0 || disc <= 1e-4)
                    return null;
                const t = (along - Math.sqrt(disc)) / l, N = { x: o.x + t * q.x, y: o.y + t * q.y, z: o.z + t * q.z };
                return { N: N, facing: Math.sqrt(disc), lat: Math.asin(N.y) * 180 / Math.PI, lon: Math.atan2(-N.z, N.x) * 180 / Math.PI };
            };
            const step = 0.01;
            return (x, y) => {
                const c = hit(x + 0.5, y + 0.5), e = hit(x + 0.5 + step, y + 0.5), s = hit(x + 0.5, y + 0.5 + step);
                if (c === null || e === null || s === null)
                    return null;
                const cap = Math.min(1, 4 * Math.cos(c.lat * Math.PI / 180));
                const length = a => Math.hypot((((a.lon - c.lon) % 360 + 540) % 360 - 180) / 360 * cap, (a.lat - c.lat) / 360) / step;
                const major = Math.max(length(e), length(s)), minor = Math.min(length(e), length(s)), stretch = major / minor - 0.25;
                if (stretch > 0.9 && stretch < 3.1 && Math.abs(stretch - Math.round(stretch)) < 0.05)
                    return null;
                c.texels = Math.max(major / Math.max(1, Math.min(4, Math.ceil(stretch))), minor);
                return c;
            };
        }

        // The place in a window { col, row } in tiles from its north-west corner, x from 0 to 6, and its weights:
        // edge, the blend over 4.8° at its open edges (0 outside), and level, that of the texels per pixel.
        function inWindow(win, ground, texels) {
            const x = (((ground.lon + 180) / 60 - win.col) % 6 + 6) % 6, y = (90 - ground.lat) / 60 - win.row;
            const edge = smoothstep(0, 0.08, x) * smoothstep(0, 0.08, 2 - x) * (win.row === 0 ? smoothstep(0, 0.08, 2 - y) : smoothstep(0, 0.08, y));
            return { x: x, y: y, edge: edge, level: 1 - smoothstep(0.25, 1, Math.log2(ground.texels * texels)) };
        }

        // The fixture's colours (tests/render/detail-fixtures.mjs, colours/) at a place, as light, and its tile.
        function tileAt(ground) {
            const col = Math.min(5, Math.floor((ground.lon + 180) / 60)), row = Math.min(2, Math.floor((90 - ground.lat) / 60)), blue = [0, 66, 132][row];
            return { name: col + "/" + row,
                day: [[255, 132][col % 2], [0, 130, 255][col >> 1], blue].map(linear),
                night: [[99, 132][col % 2], [65, 97, 130][col >> 1], blue].map(v => v / 255) };
        }

        // --- Placement ------------------------------------------------------------------

        readonly property var places: [
            { name: "Europe", view: { view: "horizon", lat: 20, lon: 13 }, date: june, win: { col: 2, row: 0 }, tiles: 2 },
            { name: "dateline-north", view: { view: "horizon", lat: 30, lon: 178 }, date: june, win: { col: 5, row: 0 }, tiles: 2 },
            { name: "dateline-south", view: { view: "horizon", lat: -50, lon: -177 }, date: december, win: { col: 5, row: 1 }, tiles: 2 },
            { name: "north-pole", view: { view: "horizon", lat: 78, lon: 20 }, date: june, win: { col: 2, row: 0 }, tiles: 2 },
            { name: "south-pole", view: { view: "horizon", lat: -78, lon: 20, heading: 180 }, date: december, win: { col: 2, row: 1 }, tiles: 2 },
            { name: "side", view: { view: "wholeEarth", lat: 1.5, lon: 28.5, zoom: 2, tilt: 0 }, date: equinox, win: { col: 2, row: 0 }, tiles: 2 }
        ]

        function test_placement_data() {
            const rows = [];
            for (const p of places)
                for (const size of [landscape, portrait])
                    for (const night of [false, true])
                        rows.push({ tag: p.name + "-" + size.name + (night ? "-night" : "-day"), place: p, size: size, night: night });
            return rows;
        }

        function test_placement(data) {
            const p = data.place, sun = data.night ? p.view.lon + 180 : p.view.lon;
            const date = data.night ? (p.date === june ? december : p.date === december ? june : equinox) : p.date;
            const view = create(data.size, Object.assign({ clockStart: sunOver(date, sun) }, p.view));
            const black = grab(view), white = grab(view, { dayMap: fixture("clouds-full.png") });
            const base = data.night ? grab(view, { nightMap: fixture("night-grey.png") }) : white;
            const image = grabTiles(view, "colours");
            compare(view.detailWindow, Qt.vector4d(p.win.col, 2, p.win.row, 1), "the window");

            const ground = groundOf(view), sunDir = view.sunDirection, seen = {};
            let inside = 0, outside = 0, changed = 0, worst = 0, where = "";
            for (let y = 0; y < data.size.height; y += 2) {
                for (let x = 0; x < data.size.width; x += 3) {
                    const g = ground(x, y);
                    if (g === null)
                        continue;
                    const w = inWindow(p.win, g, data.night ? nightTexels : dayTexels);
                    if (w.x > 2.001 && w.x < 5.999 || w.y < -0.001 || w.y > 2.001) {
                        ++outside;
                        if (image.pixel(x, y) !== base.pixel(x, y))
                            ++changed;
                        continue;
                    }
                    const sunN = g.N.x * sunDir.x + g.N.y * sunDir.y + g.N.z * sunDir.z;
                    if (w.edge < 1 || w.level < 1 || g.facing < 0.1 || data.night && sunN > -0.2)
                        continue;
                    const tile = tileAt(g), expected = data.night ? shadedNight(tile.day, tile.night) : shaded(black, white, x, y, tile.day);
                    // A white pixel at its limit gives no scale.
                    if (!data.night && Math.max(...rgb(white, x, y)) >= 254)
                        continue;
                    // A pixel on the border of two tiles may show either.
                    if (Math.abs(g.lon / 60 - Math.round(g.lon / 60)) < 0.002 || Math.abs((g.lat - 30) / 60 - Math.round((g.lat - 30) / 60)) < 0.002)
                        continue;
                    ++inside;
                    seen[tile.name] = true;
                    const d = off(rgb(image, x, y), expected);
                    if (d > worst) {
                        worst = d;
                        where = x + "," + y + " (" + g.lat.toFixed(1) + ", " + g.lon.toFixed(1) + "), tile " + tile.name + ": " + rgb(image, x, y)
                            + ", expected " + expected.map(v => v.toFixed(0));
                    }
                }
            }
            console.log(data.tag + ": " + inside + " pixels of the tiles " + Object.keys(seen).join(" ") + ", largest difference " + worst.toFixed(1)
                + (where ? " at " + where : "") + "; " + outside + " outside");
            verify(inside > 300, "pixels inside the window: " + inside);
            verify(Object.keys(seen).length >= p.tiles, "tiles seen: " + Object.keys(seen).join(" "));
            verify(worst <= 3, "at " + where);
            if (p.name === "side")
                verify(outside > 50, "pixels outside the window: " + outside);
            compare(changed, 0, "pixels outside the window that differ from the base picture");
        }

        // --- Scale and gutters ------------------------------------------------------------

        function test_pattern_data() {
            const rows = [];
            for (const p of [{ name: "four-tiles", view: { view: "wholeEarth", lat: 30, lon: 1, zoom: 5 } }, { name: "dateline", view: { view: "wholeEarth", lat: -20, lon: 179, zoom: 5 } },
                    { name: "south-pole", view: { view: "wholeEarth", lat: -86, lon: 40, zoom: 5 } }, { name: "horizon", view: { view: "horizon", lat: 10, lon: -1 } }])
                for (const size of [landscape, portrait])
                    for (const night of [false, true])
                        rows.push({ tag: p.name + "-" + size.name + (night ? "-night" : "-day"), view: p.view, size: size, night: night });
            return rows;
        }

        // Tiles and base map show one pattern that changes by up to 7 of 255 a texel. The differences that BC1's colours
        // leave, measured on llvmpipe: by day at most 6, root-mean-square 1.0 to 1.7, at night 12 and 2.6 to 3.3;
        // with gutters taken one texel too small, by day 7 to 11 and 1.7 to 4.2, at night 14 to 19 and 3.8 to 5.9.
        function test_pattern(data) {
            const south = data.view.lat < -60 !== data.night;
            const view = create(data.size, Object.assign({ clockStart: sunOver(Math.abs(data.view.lat) > 60 ? (south ? december : june) : equinox,
                data.view.lon + (data.night ? 180 : 0)), dayMap: detail("pattern-day.png"), nightMap: detail("pattern-night.png") }, data.view));
            const base = grab(view), image = grabTiles(view, "pattern"), ground = groundOf(view);
            let largest = 0, sum = 0, count = 0;
            for (let y = 0; y < data.size.height; ++y) {
                for (let x = 0; x < data.size.width; x += 2) {
                    const g = ground(x, y);
                    if (g === null || g.facing < 0.1)
                        continue;
                    const d = off(rgb(base, x, y), rgb(image, x, y));
                    largest = Math.max(largest, d);
                    sum += d * d;
                    ++count;
                }
            }
            const rms = Math.sqrt(sum / count);
            console.log(data.tag + ": largest difference " + largest + ", root-mean-square " + rms.toFixed(2) + " over " + count + " pixels");
            verify(rms > 0.1, "the tiles are drawn");
            verify(largest <= (data.night ? 14 : 8), "largest difference " + largest);
            verify(rms <= (data.night ? 4 : 2.5), "root-mean-square difference " + rms);
        }

        // --- Edges ------------------------------------------------------------------------

        function test_edges_data() {
            const rows = [];
            for (const p of [{ name: "tile-corner", view: { view: "horizon", lat: 18, lon: 0.2 } }, { name: "dateline", view: { view: "closeUp", lat: 5, lon: 179 } },
                    { name: "south-edge", view: { view: "closeUp", lat: 3, lon: 30 } }, { name: "side", view: { view: "wholeEarth", lat: 0, lon: 28, zoom: 2.4, tilt: 0 } }])
                for (const size of [landscape, portrait])
                    rows.push({ tag: p.name + "-" + size.name, view: p.view, size: size });
            return rows;
        }

        function test_edges(data) {
            const view = create(data.size, Object.assign({ clockStart: sunOver(equinox, data.view.lon), dayMap: detail("base-grey.png") }, data.view));
            const base = grab(view), largest = largestDifference(base, grabTiles(view, "grey"));
            console.log(data.tag + ": largest difference " + largest);
            verify(largest <= 2, "largest difference " + largest);
        }

        // --- The blend at the edges and the texels per pixel -------------------------------------

        // Tiles over a black base map, so the light shown is the tile's times its weight. bands: the pixels counted
        // outside the window, in its ramp and inside at full weight.
        function checkWeights(data, bands) {
            const view = create(data.size, Object.assign({ clockStart: sunOver(data.date || equinox, data.view.lon + (data.night ? 180 : 0)) }, data.view));
            const black = grab(view), white = grab(view, { dayMap: fixture("clouds-full.png") });
            const image = grabTiles(view, "colours", { dayMap: fixture("night-black.png") });
            compare(view.detailWindow, Qt.vector4d(data.win.col, 2, data.win.row, 1), "the window");
            const ground = groundOf(view), counts = { none: 0, part: 0, full: 0 };
            let worst = 0, where = "";
            for (let y = 0; y < data.size.height; ++y) {
                for (let x = 0; x < data.size.width; x += 2) {
                    const g = ground(x, y);
                    if (g === null || g.facing < 0.2)
                        continue;
                    const day = inWindow(data.win, g, dayTexels), night = inWindow(data.win, g, nightTexels), w = data.night ? night : day;
                    if (data.edgesOnly && w.level < 1)
                        continue;
                    const weight = w.edge * w.level;
                    counts[weight === 0 ? "none" : weight === 1 ? "full" : "part"] += 1;
                    if (Math.abs(g.lon / 60 - Math.round(g.lon / 60)) < 0.002 || Math.abs((g.lat - 30) / 60 - Math.round((g.lat - 30) / 60)) < 0.002)
                        continue;
                    const tile = tileAt(g);
                    const expected = data.night ? shadedNight(tile.day.map(l => l * day.edge * day.level), tile.night.map(l => l * weight))
                        : shaded(black, white, x, y, tile.day.map(l => l * weight));
                    const d = off(rgb(image, x, y), expected);
                    if (d > worst) {
                        worst = d;
                        where = x + "," + y + " (" + g.lat.toFixed(1) + ", " + g.lon.toFixed(1) + "), weight " + weight.toFixed(3) + ": " + rgb(image, x, y)
                            + ", expected " + expected.map(v => v.toFixed(0));
                    }
                }
            }
            console.log(data.tag + ": " + JSON.stringify(counts) + ", largest difference " + worst.toFixed(1) + " at " + where);
            for (const band of bands)
                verify(counts[band] >= 100, band + ": " + counts[band] + " pixels");
            verify(worst <= 4, "at " + where);
        }

        function test_blend_data() {
            const close = { view: "wholeEarth", zoom: 2, tilt: 0 };
            return [
                { tag: "east-edge", size: landscape, view: Object.assign({ lat: 5, lon: 28.5 }, close), win: { col: 2, row: 0 } },
                { tag: "west-edge", size: landscape, view: Object.assign({ lat: 5, lon: -28.5 }, close), win: { col: 2, row: 0 } },
                { tag: "west-edge-dateline", size: landscape, view: Object.assign({ lat: 5, lon: 151.5 }, close), win: { col: 5, row: 0 } },
                { tag: "south-edge", size: portrait, view: Object.assign({ lat: 1.5, lon: 5 }, close), win: { col: 2, row: 0 } },
                { tag: "north-edge", size: portrait, view: Object.assign({ lat: -1.5, lon: 5 }, close), win: { col: 2, row: 1 } }
            ];
        }

        function test_blend(data) {
            data.edgesOnly = true;
            checkWeights(data, ["none", "part", "full"]);
        }

        // Towards a pole the map ends without a ramp.
        function test_noBlendAtThePoles_data() {
            return [
                { tag: "north", size: landscape, view: { view: "wholeEarth", zoom: 5, tilt: 0, lat: 84, lon: 5 }, date: june, win: { col: 2, row: 0 } },
                { tag: "south", size: portrait, view: { view: "wholeEarth", zoom: 5, tilt: 0, lat: -84, lon: 5 }, date: december, win: { col: 2, row: 1 } }
            ];
        }

        function test_noBlendAtThePoles(data) {
            data.edgesOnly = true;
            checkWeights(data, ["full"]);
        }

        function test_texelsPerPixel_data() {
            const at = zoom => ({ view: "wholeEarth", zoom: zoom, tilt: 0, lat: 20, lon: 5 }), win = { col: 2, row: 0 };
            const rows = [];
            for (const size of [landscape, portrait]) {
                rows.push({ tag: "fine-" + size.name, size: size, view: at(1.9), win: win, bands: ["part", "full"] });
                rows.push({ tag: "coarse-" + size.name, size: size, view: at(1.51), win: win, bands: ["none", "part"] });
                rows.push({ tag: "coarse-" + size.name + "-night", size: size, view: at(1.51), win: win, bands: ["none", "part"], night: true });
            }
            return rows;
        }

        function test_texelsPerPixel(data) {
            checkWeights(data, data.bands);
        }

        // --- Relief and water ---------------------------------------------------------------

        // A map whose normal leans to the east by the relief amount 0.35, the Sun 40° east of the camera, white base
        // and the red channel of tiles that are fully red.
        function test_relief_data() {
            return [landscape, portrait].map(size => ({ tag: size.name, size: size }));
        }

        function test_relief(data) {
            const view = create(data.size, { view: "wholeEarth", zoom: 5, tilt: 0, lat: 10, lon: -30, clockStart: sunOver(equinox, 10) });
            const black = grab(view), flat = grab(view, { dayMap: fixture("clouds-full.png") });
            const base = grab(view, { normalSpecularMap: detail("tilted.png") }), tiles = grabTiles(view, "colours");
            const ground = groundOf(view), sun = view.sunDirection;
            const lean = (N, share) => {   // the lit term with the relief's share
                const r = Math.hypot(N.x, N.z), t = 0.35 * share * 1, b = 0.35 * share * (128 / 255 * 2 - 1);
                const T = { x: -N.z / r, y: 0, z: N.x / r };
                const B = { x: N.y * T.z - N.z * T.y, y: N.z * T.x - N.x * T.z, z: N.x * T.y - N.y * T.x };
                const M = { x: N.x + t * T.x + b * B.x, y: N.y + t * T.y + b * B.y, z: N.z + t * T.z + b * B.z };
                return 0.04 + 0.95 * Math.max(0, (M.x * sun.x + M.y * sun.y + M.z * sun.z) / Math.hypot(M.x, M.y, M.z));
            };
            let count = 0, worstBase = 0, worstTiles = 0, steps = 0;
            for (let y = 0; y < data.size.height; y += 3) {
                for (let x = 0; x < data.size.width; x += 3) {
                    const g = ground(x, y);
                    if (g === null || g.texels * dayTexels > 1.15 || g.lon < -55 || g.lon > -1)
                        continue;
                    const none = linear(black.red(x, y)), light = (linear(flat.red(x, y)) - none) / lean(g.N, 0);
                    const show = share => encoded(none + light * lean(g.N, share));
                    ++count;
                    steps += Math.abs(show(1) - show(0.15)) / show(0) * 255;
                    worstBase = Math.max(worstBase, Math.abs(base.red(x, y) - show(1)));
                    worstTiles = Math.max(worstTiles, Math.abs(tiles.red(x, y) - show(0.15)));
                }
            }
            console.log(data.tag + ": " + count + " pixels, largest difference with the whole relief " + worstBase.toFixed(1) + ", with 15 % under the tiles "
                + worstTiles.toFixed(1) + ", between the two " + (steps / count).toFixed(1));
            verify(count > 1000);
            verify(steps / count > 10, "the relief shows");
            verify(worstBase <= 2, "the relief of the base picture is off by " + worstBase);
            verify(worstTiles <= 2, "the relief under the tiles is off by " + worstTiles);
        }

        // The colours of the fixture's folders of one colour (tests/render/detail-fixtures.mjs).
        readonly property var colours: ({ water: [0, 65, 132], land: [132, 130, 66], deep: [0, 4, 16], dark: [0, 8, 0], forest: [24, 40, 8],
            snow: [90, 105, 123], ice: [189, 190, 189], white: [255, 255, 255], shallow: [25, 73, 132], lake: [8, 28, 16], blueice: [99, 150, 197],
            brown: [115, 89, 49], redland: [165, 113, 66], sand: [222, 186, 132], salt: [222, 219, 214], rock: [49, 49, 49] })

        // The Sun and the camera over one place, where the glint is strongest. Tiles of each colour that are all water, hold
        // none, one half or a little of it, over a map with the same water, look like the base map of this colour with that
        // map, and show the share of the full glint that the row names: the water decides, not the colour, but ground as
        // bright as ice, salt or sand has none, and beside a little water only blue ground has it. Grey ground beside water passes
        // for a mix of snow and water, so ice over one half of water keeps the share that its brightness leaves; redder ground
        // does not. The full glint is that of almost black ground at this place.
        function test_ocean_data() {
            const rows = [];
            for (const size of [landscape, portrait])
                for (const [folder, water, share] of [["water", "sea", 1], ["water", "land", 0], ["water", "little", 1],
                    ["deep", "sea", 1], ["shallow", "sea", 1], ["lake", "sea", 1], ["dark", "sea", 1], ["dark", "land", 0], ["dark", "half", 1],
                    ["forest", "sea", 1], ["forest", "land", 0], ["forest", "half", 0.5], ["forest", "little", 0],
                    ["brown", "sea", 1], ["brown", "land", 0], ["brown", "half", 0.5], ["brown", "little", 0],
                    ["redland", "land", 0], ["snow", "sea", 1], ["snow", "land", 0], ["land", "sea", 1], ["land", "land", 0],
                    ["blueice", "sea", 0.25], ["blueice", "land", 0], ["ice", "sea", 0], ["ice", "half", 0.27], ["ice", "land", 0],
                    ["white", "sea", 0], ["salt", "land", 0], ["sand", "sea", 0], ["sand", "half", 0], ["sand", "land", 0], ["rock", "half", 0.5]])
                    rows.push({ tag: folder + "-over-" + water + "-" + size.name, size: size, folder: folder, water: water, share: share });
            return rows;
        }

        function test_ocean(data) {
            const maps = { sea: fixture("ocean.png"), land: fixture("flat.png"), half: detail("half.png"), little: detail("little.png") };
            const view = create(data.size, { view: "wholeEarth", zoom: 5, tilt: 0, lat: 0, lon: 13, clockStart: sunOver(equinox, 13) });
            const x = data.size.width / 2, y = data.size.height / 2;
            // The tile's colour without a glint, from a black and a white day map over a map without water.
            const black = grab(view), white = grab(view, { dayMap: fixture("clouds-full.png") });
            const dry = shaded(black, white, x, y, colours[data.folder].map(linear));
            const glint = linear(rgb(grab(view, { dayMap: detail("base-dark.png"), normalSpecularMap: maps.sea }), x, y)[2]) - linear(black.blue(x, y));
            const base = rgb(grab(view, { dayMap: detail("base-" + data.folder + ".png"), normalSpecularMap: maps[data.water] }), x, y);
            const tiles = rgb(grabTiles(view, data.folder + "-" + data.water), x, y);
            // In blue, the channel in which the glint clips last.
            const share = (linear(tiles[2]) - linear(dry[2])) / glint;
            console.log(data.tag + ": base " + base + ", without a glint " + dry.map(v => v.toFixed(0)) + ", tiles " + tiles + ", share of the full glint " + share.toFixed(2));
            verify(glint > 0.2, "no glint reaches the place");
            verify(off(tiles, base) <= 2, "the tiles do not look like the base map");
            if (data.share === 0)
                verify(off(tiles, dry) <= 2, "glint where there is no water");
            else
                verify(Math.abs(share - data.share) <= 0.05, "share of the glint " + share);
        }

        // A coast that tiles and map both have at 30° E, blue sea to the west and forest to the east. The tiles have texels of
        // 0.23°; the map's water ends over about 5 of them, from full 2.7 texels west of the coast to none 2.7 texels east of it. The
        // blue sea glints in full up to the coast, the forest not at all from the ramp's end on. Over forest on both sides
        // the same ramp takes glint from the west.
        function test_coast_data() {
            return [landscape, portrait].map(size => ({ tag: size.name, size: size }));
        }

        function test_coast(data) {
            const view = create(data.size, { view: "wholeEarth", zoom: 5, tilt: 0, lat: 0, lon: 30, clockStart: sunOver(equinox, 30),
                dayMap: detail("base-deep.png"), normalSpecularMap: fixture("ocean.png") });
            const sea = grab(view), forest = { dayMap: detail("base-forest.png") };
            const wetForest = grab(view, forest), land = grab(view, { normalSpecularMap: fixture("flat.png") });
            const ramp = grab(view, { normalSpecularMap: detail("coast-mask.png") });
            const tiles = grabTiles(view, "coast");
            const ground = groundOf(view), win = { col: view.detailWindow.x, row: view.detailWindow.z };
            let west = 0, east = 0, fading = 0, worstWest = 0, worstEast = 0, faded = 0;
            for (let y = 0; y < data.size.height; ++y) {
                for (let x = 0; x < data.size.width; ++x) {
                    const g = ground(x, y);
                    if (g === null || g.lon <= 0 || g.lon >= 60)
                        continue;
                    const w = inWindow(win, g, dayTexels), texels = (g.lon - 30) * dayTexels / 360;
                    if (w.edge < 1 || w.level < 1)
                        continue;
                    if (texels < -1) {
                        ++west;
                        worstWest = Math.max(worstWest, off(rgb(tiles, x, y), rgb(sea, x, y)));
                        if (texels > -1.5) {
                            ++fading;
                            faded = Math.max(faded, off(rgb(ramp, x, y), rgb(wetForest, x, y)));
                        }
                    } else if (texels > 3) {
                        ++east;
                        worstEast = Math.max(worstEast, off(rgb(tiles, x, y), rgb(land, x, y)));
                    }
                }
            }
            console.log(data.tag + ": " + west + " pixels of sea, largest difference " + worstWest + ", " + east + " of land, largest difference "
                + worstEast + ", the ramp over forest at " + fading + " pixels west of the coast " + faded);
            verify(west > 1000 && east > 1000 && fading > 100);
            verify(faded > 10, "the ramp does not reach the sea beside the coast");
            verify(worstWest <= 3, "the sea is off by " + worstWest);
            verify(worstEast <= 3, "the land is off by " + worstEast);
        }

        // The same coast with blue sea to the west and snow to the east. Between two texels the picture mixes both, and no pixel
        // within 3 texels of the coast is darker than the darker or brighter than the brighter of the two sides, each taken at the
        // same pixel: the sea glinting in full and the snow without a glint.
        function test_snowyCoast_data() {
            return [landscape, portrait].map(size => ({ tag: size.name, size: size }));
        }

        function test_snowyCoast(data) {
            const view = create(data.size, { view: "wholeEarth", zoom: 5, tilt: 0, lat: 0, lon: 30, clockStart: sunOver(equinox, 30),
                dayMap: detail("base-snowfield.png") });
            const snow = grab(view), dry = grab(view, { dayMap: detail("base-water.png") }), sea = grab(view, { normalSpecularMap: fixture("ocean.png") });
            view.normalSpecularMap = detail("coast-mask.png");
            const tiles = grabTiles(view, "snowy-coast");
            const ground = groundOf(view), win = { col: view.detailWindow.x, row: view.detailWindow.z };
            const light = (image, x, y) => rgb(image, x, y).map(linear).reduce((a, b) => a + b);
            let pixels = 0, darkest = 9, brightest = 0;
            for (let y = 0; y < data.size.height; ++y) {
                for (let x = 0; x < data.size.width; ++x) {
                    const g = ground(x, y);
                    if (g === null || Math.abs(g.lon - 30) * dayTexels / 360 > 3)
                        continue;
                    const w = inWindow(win, g, dayTexels), water = light(sea, x, y), land = light(snow, x, y), drawn = light(tiles, x, y);
                    if (w.edge < 1 || w.level < 1 || water < 3 * light(dry, x, y))
                        continue;
                    ++pixels;
                    darkest = Math.min(darkest, drawn / Math.min(water, land));
                    brightest = Math.max(brightest, drawn / Math.max(water, land));
                }
            }
            console.log(data.tag + ": " + pixels + " pixels, the darkest has " + darkest.toFixed(2) + " of the darker side, the brightest "
                + brightest.toFixed(2) + " of the brighter side");
            verify(pixels > 300, "only " + pixels + " pixels at the coast");
            verify(darkest >= 0.75, "a dark line: " + darkest);
            verify(brightest <= 1.1, "a bright line: " + brightest);
        }

        // The glint across the window's east and west edges, over tiles and a base map of one colour with the same water: deep
        // ocean that is all water, and brown and blue ground with a coast and a river that run obliquely through the edge
        // (banks.png, tests/render/detail-fixtures.mjs). The Sun is 70° beyond the camera, which puts the glint on the edge;
        // heading 90 brings that edge into the portrait frame. No pixel is off by more than 2 % of full scale; with the banks
        // those with more than one texel of the tiles are left out, where the base picture's filter mixes in its next level.
        function test_glintEdge_data() {
            const rows = [];
            for (const e of [{ name: "east", lon: 28.5, side: 1, col: 2 }, { name: "west", lon: -28.5, side: -1, col: 2 },
                { name: "west-dateline", lon: 151.5, side: -1, col: 5 }])
                for (const [colour, folder, water] of [["deep", "deep-sea", "ocean.png"], ["brown", "brown-banks", "detail/banks.png"], ["water", "water-banks", "detail/banks.png"]])
                    for (const size of [landscape, portrait])
                        rows.push({ tag: folder + "-" + e.name + "-" + size.name, size: size, heading: size === portrait ? 90 : 0, edge: e, colour: colour,
                            folder: folder, water: water });
            return rows;
        }

        function test_glintEdge(data) {
            const e = data.edge, win = { col: e.col, row: 0 };
            const view = create(data.size, { view: "wholeEarth", zoom: 2, tilt: 0, heading: data.heading, lat: 5, lon: e.lon,
                clockStart: sunOver(equinox, e.lon + 70 * e.side), dayMap: detail("base-" + data.colour + ".png") });
            const land = grab(view), sea = grab(view, { normalSpecularMap: fixture("ocean.png") });
            const base = grab(view, { normalSpecularMap: fixture(data.water) }), tiles = grabTiles(view, data.folder);
            compare(view.detailWindow, Qt.vector4d(win.col, 2, win.row, 1), "the window");
            const ground = groundOf(view);
            const even = data.water === "ocean.png";
            let blend = 0, glint = 0, wet = 0, dry = 0, worst = 0, where = "", compared = 0;
            for (let y = 0; y < data.size.height; ++y) {
                for (let x = 0; x < data.size.width; ++x) {
                    const g = ground(x, y);
                    if (even || g !== null && g.texels * nightTexels <= 1) {
                        const d = off(rgb(tiles, x, y), rgb(base, x, y));
                        ++compared;
                        if (d > worst) {
                            worst = d;
                            where = x + "," + y + ": " + rgb(tiles, x, y) + ", expected " + rgb(base, x, y);
                        }
                    } else {
                        continue;
                    }
                    if (g === null)
                        continue;
                    const w = inWindow(win, g, nightTexels), weight = w.edge * w.level, full = off(rgb(sea, x, y), rgb(land, x, y));
                    if (w.edge === 1 || weight <= 0.2 || weight >= 0.8)
                        continue;
                    ++blend;
                    glint = Math.max(glint, full);
                    if (full >= 40) {
                        wet += off(rgb(base, x, y), rgb(sea, x, y)) <= 2;
                        dry += off(rgb(base, x, y), rgb(land, x, y)) <= 2;
                    }
                }
            }
            console.log(data.tag + ": " + compared + " pixels compared, " + blend + " in the blend, the glint there " + glint + ", " + wet + " of water and " + dry
                + " of land in it, largest difference " + worst + " at " + where);
            verify(blend >= 100);
            verify(glint >= 40, "no glint in the blend at the edge");
            verify(wet >= 20 && (even || dry >= 20), "no water or no land in the blend");
            verify(worst <= 0.02 * 255, "the glint is off at " + where);
        }

        // Tiles that are all water over a relief and water map without any, and dry tiles over one that is all water, in the
        // views of test_glintEdge(). Brown ground glints by the water alone (test_ocean()), so every pixel shows the share of
        // the full glint that the rule gives for the tiles' water, taken by the night tiles' weight.
        function test_differentWater_data() {
            const rows = [];
            for (const e of [{ name: "east", lon: 28.5, side: 1, col: 2 }, { name: "west-dateline", lon: 151.5, side: -1, col: 5 }])
                for (const [name, folder, map, water] of [["wet-tiles", "brown-sea", "dry.ktx", 1], ["dry-tiles", "brown-land", "sea.ktx", 0]])
                    for (const size of [landscape, portrait])
                        rows.push({ tag: name + "-" + e.name + "-" + size.name, size: size, heading: size === portrait ? 90 : 0, edge: e, folder: folder, map: map, water: water });
            return rows;
        }

        function test_differentWater(data) {
            const e = data.edge, win = { col: e.col, row: 0 };
            const view = create(data.size, { view: "wholeEarth", zoom: 2, tilt: 0, heading: data.heading, lat: 5, lon: e.lon,
                clockStart: sunOver(equinox, e.lon + 70 * e.side), dayMap: detail("base-brown.png"), normalSpecularMap: fixture("dry.ktx") });
            const land = grab(view), sea = grab(view, { normalSpecularMap: fixture("sea.ktx") });
            const tiles = grabTiles(view, data.folder, { normalSpecularMap: fixture(data.map) });
            compare(view.detailWindow, Qt.vector4d(win.col, 2, win.row, 1), "the window");
            const ground = groundOf(view), counts = { outside: 0, blend: 0, inside: 0 }, worst = { outside: 0, blend: 0, inside: 0 };
            let where = "";
            for (let y = 0; y < data.size.height; ++y) {
                for (let x = 0; x < data.size.width; ++x) {
                    const g = ground(x, y), dry = rgb(land, x, y), wet = rgb(sea, x, y);
                    if (g === null || off(wet, dry) < 40 || Math.max(...wet) >= 254)
                        continue;
                    const w = inWindow(win, g, nightTexels), weight = w.edge * w.level, band = weight === 0 ? "outside" : weight === 1 ? "inside" : "blend";
                    const share = smoothstep(0.25, 0.75, data.water === 1 ? weight : 1 - weight);
                    const expected = dry.map((v, c) => encoded(linear(v) + share * (linear(wet[c]) - linear(v)))), d = off(rgb(tiles, x, y), expected);
                    ++counts[band];
                    if (d > worst[band]) {
                        worst[band] = d;
                        if (band === "blend")
                            where = x + "," + y + ", weight " + weight.toFixed(3) + ": " + rgb(tiles, x, y) + ", expected " + expected.map(v => v.toFixed(0));
                    }
                }
            }
            console.log(data.tag + ": pixels " + JSON.stringify(counts) + ", largest differences " + JSON.stringify(worst) + ", in the blend at " + where);
            for (const band in counts)
                verify(counts[band] >= 100, band + ": " + counts[band] + " pixels with a glint");
            verify(worst.outside <= 2, "outside the window: " + worst.outside);
            verify(worst.inside <= 2, "inside the window: " + worst.inside);
            verify(worst.blend <= 4, "in the blend at " + where);
        }

        // Dusk, where a night tile gives the water and the lights to the same pixels: brown ground with the lights of the
        // pattern and the water of banks.png, in tiles and base maps alike.
        function test_dusk_data() {
            return [landscape, portrait].map(size => ({ tag: size.name, size: size }));
        }

        function test_dusk(data) {
            const view = create(data.size, { view: "horizon", heading: 90, lat: 5, lon: 13, clockStart: sunOver(equinox, 13 + 95), dayMap: detail("base-brown.png") });
            const neither = grab(view), water = grab(view, { normalSpecularMap: detail("banks.png") });
            const both = grab(view, { nightMap: detail("pattern-night.png") }), lights = grab(view, { normalSpecularMap: fixture("flat.png") });
            const tiles = grabTiles(view, "dusk", { normalSpecularMap: detail("banks.png") });
            let shared = 0, lit = 0, wet = 0, largest = 0, sum = 0, count = 0;
            for (let y = 0; y < data.size.height; ++y) {
                for (let x = 0; x < data.size.width; ++x) {
                    const none = rgb(neither, x, y), l = off(rgb(lights, x, y), none), w = off(rgb(water, x, y), none), d = off(rgb(tiles, x, y), rgb(both, x, y));
                    lit += l >= 20;
                    wet += w >= 20;
                    shared += l >= 8 && w >= 8;
                    largest = Math.max(largest, d);
                    sum += d * d;
                    ++count;
                }
            }
            const rms = Math.sqrt(sum / count);
            console.log(data.tag + ": " + lit + " pixels with lights, " + wet + " with a glint, " + shared + " with both, largest difference " + largest
                + ", root-mean-square " + rms.toFixed(2));
            verify(lit >= 100 && wet >= 100 && shared >= 100, "lights and glint show together");
            verify(largest <= 14, "largest difference " + largest);
            verify(rms <= 4, "root-mean-square difference " + rms);
        }

        // --- The small relief picture -----------------------------------------------------------

        readonly property string smallPicture: Qt.resolvedUrl("../../build/package/contents/textures/relief-water-coarse.ktx").toString()

        // The shipped small picture against its own levels as ordinary pictures (small-level-<n>.png,
        // tests/render/water-fixtures.mjs), over the Mediterranean and the Alps with the Sun 60° further east. In the pixels that have
        // 2^n texels of the picture both show level n.
        function test_smallPicture_data() {
            const rows = [];
            for (const c of [{ level: 0, zoom: 1.733 }, { level: 1, zoom: 1.033 }, { level: 2, zoom: 0.581 }])
                for (const size of [landscape, portrait])
                    rows.push({ tag: Math.pow(2, c.level) + "-texels-" + size.name, size: size, level: c.level, zoom: c.zoom });
            return rows;
        }

        function test_smallPicture(data) {
            const view = create(data.size, { view: "wholeEarth", zoom: data.zoom, tilt: 0, lat: 42, lon: 14, clockStart: sunOver(june, 74),
                dayMap: detail("base-brown.png"), normalSpecularMap: smallPicture });
            const drawn = grab(view), dry = grab(view, { normalSpecularMap: fixture("flat.png") });
            const level = grab(view, { normalSpecularMap: fixture("small-level-" + data.level + ".png") }), ground = groundOf(view);
            let count = 0, wet = 0, bent = 0, worst = 0, where = "";
            for (let y = 0; y < data.size.height; ++y) {
                for (let x = 0; x < data.size.width; ++x) {
                    const g = ground(x, y);
                    if (g === null || g.facing < 0.3 || Math.abs(Math.log2(g.texels * 1536) - data.level) > 0.1)
                        continue;
                    ++count;
                    const relief = rgb(level, x, y)[0] - rgb(dry, x, y)[0], d = off(rgb(drawn, x, y), rgb(level, x, y));
                    wet += relief >= 40;
                    bent += Math.abs(relief) >= 3 && Math.abs(relief) < 20;
                    if (d > worst) {
                        worst = d;
                        where = x + "," + y + " (" + g.lat.toFixed(1) + ", " + g.lon.toFixed(1) + "): " + rgb(drawn, x, y) + ", expected " + rgb(level, x, y);
                    }
                }
            }
            console.log(data.tag + ": " + count + " pixels, " + wet + " with a glint, " + bent + " changed by the relief, largest difference " + worst + " at " + where);
            verify(count >= 500 && wet >= 20 && bent >= 20, "water and relief show");
            verify(worst <= 10, "at " + where);
        }

        // More than 64 texels a pixel, in a frame of 32×18 pixels: the last level, 24 texels wide, and nothing of the unused rest
        // of the file beside it.
        function test_smallPictureLastLevel_data() {
            return [{ tag: "landscape", size: { width: 32, height: 18, screen: [32, 18] } }, { tag: "portrait", size: { width: 18, height: 32, screen: [18, 32] } }];
        }

        function test_smallPictureLastLevel(data) {
            const view = create(data.size, { view: "wholeEarth", zoom: 0.25, tilt: 0, lat: 42, lon: 14, clockStart: sunOver(june, 74),
                dayMap: detail("base-brown.png"), normalSpecularMap: smallPicture });
            const drawn = grab(view), level = grab(view, { normalSpecularMap: fixture("small-level-6.png") }), ground = groundOf(view);
            let count = 0, worst = 0, where = "";
            for (let y = 0; y < data.size.height; ++y) {
                for (let x = 0; x < data.size.width; ++x) {
                    const g = ground(x, y), d = off(rgb(drawn, x, y), rgb(level, x, y));
                    if (g === null || g.texels * 1536 <= 64)
                        continue;
                    ++count;
                    if (d > worst) {
                        worst = d;
                        where = x + "," + y + ": " + rgb(drawn, x, y) + ", expected " + rgb(level, x, y);
                    }
                }
            }
            console.log(data.tag + ": " + count + " pixels, largest difference " + worst + " at " + where);
            verify(count >= 12, "only " + count + " pixels");
            verify(worst <= 8, "at " + where);
        }

        // --- Folders without usable tiles ----------------------------------------------------

        function test_unusableFolder_data() {
            const rows = [];
            for (const f of [{ folder: "nowhere", warnings: 0 }, { folder: "incomplete", warnings: 1 }, { folder: "damaged", warnings: 1, qt: true }, { folder: "sizes", warnings: 1 }])
                for (const size of [landscape, portrait])
                    rows.push(Object.assign({ tag: f.folder + "-" + size.name, size: size }, f));
            return rows;
        }

        function test_unusableFolder(data) {
            // Each ignoreWarning takes one message; any further one fails.
            for (let i = 0; i < data.warnings; ++i)
                ignoreWarning(/DetailTiles: .*; the 8K maps are shown instead/);
            if (data.qt) {
                ignoreWarning(/Invalid values in header of KTX file day-4-0\.ktx/);
                ignoreWarning(/QML Image: Error decoding: .*day-4-0\.ktx/);
            }
            // The window of columns 3 and 4, with the tile that is damaged or of another size.
            const view = create(data.size, { view: "horizon", lat: 20, lon: 60, clockStart: sunOver(june, 100), dayMap: fixture("quadrants.png"),
                nightMap: fixture("night-grey.png") });
            const base = grab(view);
            view.detailTileBase = detail(data.folder + "/");
            view.detailTiles = true;
            tryVerify(() => tileLayer(view).failed, 30000, "the folder is not refused");
            wait(200);
            // grab() waits for the fine picture.
            const image = grab(view);
            verify(!view.detailShown);
            compare(findChild(view, "coarseReliefImage").source.toString(), "", "the small relief picture is released");
            compare(view.detailWindow, Qt.vector4d(0, 0, 0, 0));
            verifySame(image, base, "the picture without tiles");
        }

        // --- Where no tiles are shown ---------------------------------------------------------

        function test_noTiles_data() {
            const elements = Reference.ELEMENT_SETS.find(s => s.source === "celestrak-1.raw").elements;
            const iss = { clockStart: Date.UTC(2026, 11, 23, 5, 8), issUrl: "http://127.0.0.1:9/iss-off", issElementsOverride: elements };
            const rows = [];
            for (const c of [{ name: "zoom-1.5", props: { zoom: 1.5 } }, { name: "mars", props: { body: "mars", zoom: 3 } }, { name: "sun", props: { body: "sun", zoom: 3 } },
                    { name: "earth-moon", props: { view: "earthMoon" } }, { name: "iss-chase", props: Object.assign({ view: "issChase" }, iss) },
                    { name: "iss-above", props: Object.assign({ view: "issAbove" }, iss) }, { name: "zoom-1.51", props: { zoom: 1.51 }, shown: true }])
                for (const size of [landscape, portrait])
                    rows.push({ tag: c.name + "-" + size.name, size: size, props: c.props, shown: c.shown === true });
            return rows;
        }

        function test_noTiles(data) {
            const view = create(data.size, Object.assign({ lat: 10, lon: 13, clockStart: sunOver(equinox, 13), dayMap: fixture("clouds-full.png") }, data.props));
            const model = () => findChild(view, "issModel");
            if (data.props.issUrl)
                tryVerify(() => view.ready && model() !== null && model().shown, 30000, "the station is not shown");
            const base = grab(view);
            view.detailTileBase = detail("colours/");
            view.detailTiles = true;
            if (data.shown) {
                tryVerify(() => view.detailShown, 30000, "a close view shows tiles");
                return;
            }
            wait(200);
            const image = grab(view);
            compare(tileLayer(view).filesRequested, 0, "files requested");
            verify(!view.detailShown);
            verifySame(image, base, "the picture without tiles");
        }

        // --- Reference cases ----------------------------------------------------------------

        function test_reference_data() {
            const rows = [];
            for (const c of [{ name: "detail-horizon", folder: "colours", time: "2026-06-21T11:00:00Z", view: "horizon", lat: 58, lon: 24 },
                    { name: "detail-dateline", folder: "pattern", time: "2026-03-20T06:00:00Z", view: "closeUp", lat: 25, lon: 179 }])
                for (const size of medium)
                    rows.push({ tag: c.name + "-" + size.name, c: c, size: size });
            return rows;
        }

        function test_reference(data) {
            const c = data.c, textures = "../../build/package/contents/textures/";
            const view = create(data.size, { view: c.view, lat: c.lat, lon: c.lon, clockStart: Date.parse(c.time), dayMap: Qt.resolvedUrl(textures + "day.ktx"),
                nightMap: Qt.resolvedUrl(textures + "night-linear.ktx"), normalSpecularMap: Qt.resolvedUrl(textures + "relief-water.ktx") });
            grabTiles(view, c.folder).save(localPath("../../build/render/" + data.tag + ".png"));
        }
    }
}
