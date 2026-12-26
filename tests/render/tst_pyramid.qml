// SPDX-License-Identifier: MIT
// Headless render tests of the Earth's 8K maps in the assembled EarthView (build/package): the packed
// BC1 pyramids day.ktx and night-linear.ktx and the shader's sampling of them (shaders/earth.frag
// sampleMap(), docs/renderer.md "Filtering"), in landscape and portrait frames:
// - the shipped maps load and a view with its default maps becomes ready;
// - with levels.ktx, a map whose levels have one colour each, every probed ground point shows the mix of
//   the two levels that its texels per pixel select: below the camera in a far, a middle and a close view,
//   and along the ±180° meridian and around the south pole, where the levels border on one another and on
//   the unused black rest of the texture. The expected level comes from camera.mjs, not from the shader;
// - with seam.ktx, a map that rises steeply across the ±180° meridian, no step larger than elsewhere on the
//   slope shows there in a close view;
// - a live view shows the same picture after its map changed from a pyramid to an ordinary picture and back,
//   also with a pyramid by day and an ordinary picture by night;
// - at 4K, the city lights of the shipped night map in Far Out and Whole Earth stay close to an ordinary
//   picture of its level 0 with Qt's full mip chain: they do not alias;
// - the relief and water map's smaller levels: a river one texel wide reflects as much sunlight as its area at 1, 2 and
//   4 texels a pixel, and the pixel of an island smaller than itself glints by the share of sea in it;
// - dark green ground without any red beside a little water does not glint like the sea;
// - at a shore of snow no dark line separates the glinting water from the snow, where the picture mixes the two, also in a
//   view whose pixels hold several texels, and on the shipped maps at the places of docs/renderer.md "Render tests";
// - reference cases of 960×540 and 540×960 pixels in the views where the 8K maps show most.
// The shading is affine in the map's light, so two views of the same camera with an all-black and an
// all-white day map turn a drawn pixel into the light of the map at that point (light()).
// The glint adds to the map's light, so grabs with the water maps dry.ktx and sea.ktx give the share of the full glint
// that a water map shows at a pixel (waterShare()).
// Every view has clouds, night sky and eclipses off. The fixtures (build/render/fixtures/) are written by
// tools/render-test.sh, the pyramids by tests/render/pyramid-fixtures.mjs and tests/render/water-fixtures.mjs. The window needs an X screen of
// at least 3840×3840.
import QtQuick
import QtTest
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/astronomy.mjs" as Astronomy

Item {
    id: root

    width: 3840
    height: 3840

    TestCase {
        name: "Pyramid"
        when: windowShown

        readonly property var small: [{ name: "landscape", width: 320, height: 180 }, { name: "portrait", width: 180, height: 320 }]
        readonly property var medium: [{ name: "landscape", width: 960, height: 540 }, { name: "portrait", width: 540, height: 960 }]
        readonly property var large: [{ name: "landscape", width: 3840, height: 2160 }, { name: "portrait", width: 2160, height: 3840 }]
        readonly property real deg: Math.PI / 180
        // The levels' colours in levels.ktx (tests/render/pyramid-fixtures.mjs), 1 = full light.
        readonly property var levelColours: [[1, 0, 0], [0, 1, 0], [0, 0, 1], [1, 1, 0], [1, 0, 1], [0, 1, 1], [1, 1, 1]]
        readonly property int levelsWidth: 1024

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        // --- Helpers ------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/render/fixtures/" + name).toString();
        }

        function localPath(relative) {
            return decodeURIComponent(Qt.resolvedUrl(relative).toString().replace(/^file:\/\//, ""));
        }

        // A view of the given size and properties (props.time: the instant shown); maps left out are the
        // view's defaults.
        function create(size, props) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            frameSpy.target = root.Window.window;
            const initial = Object.assign({ width: size.width, height: size.height, motion: "fixed", timeScale: 0, cloudMode: "off",
                nightSky: false, solarEclipse: false, clockStart: new Date(props.time).getTime() }, props);
            delete initial.time;
            const view = createTemporaryObject(component, root, initial);
            verify(view, "EarthView could not be instantiated");
            return view;
        }

        // Waits until the view shows the globe with its maps and returns a grab of it.
        function grab(view) {
            const effect = findChild(view, "earthEffect");
            const loaded = (name, map) => findChild(view, name).status === Image.Ready && findChild(view, name).source.toString() === map.toString();
            tryVerify(() => view.ready && loaded("dayMapImage", view.dayMap) && loaded("nightMapImage", view.nightMap)
                && loaded("normalSpecularImage", view.normalSpecularMap), 60000,
                "the view did not become ready");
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

        // A day-side view without city lights, relief and ocean, over the sub-solar region.
        readonly property string dayTime: "2024-03-20T12:00:00Z"

        function plain(dayMap, props) {
            return Object.assign({ time: dayTime, dayMap: fixture(dayMap), nightMap: fixture("night-black.png"),
                normalSpecularMap: fixture("flat.png") }, props);
        }

        // The instant at which the Sun stands over the longitude lon on the day of an instant at noon, the March equinox by
        // default.
        function noonAt(lon, noon) {
            const time = Date.parse(noon || dayTime), sun = Astronomy.subsolarOfDate(time);
            return new Date(time + (sun.lon - lon) * 240000).toISOString();
        }

        function linear(byte) {
            const c = byte / 255;
            return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
        }

        function encoded(l) {
            return 255 * (l <= 0.0031308 ? 12.92 * l : 1.055 * Math.pow(l, 1 / 2.4) - 0.055);
        }

        function rgb(image, x, y) {
            return [image.red(x, y), image.green(x, y), image.blue(x, y)];
        }

        // Grabs of one camera with the day map given and with all-black and all-white ordinary maps.
        function calibrated(size, dayMap, props) {
            const view = create(size, plain(dayMap, props));
            const result = { width: size.width, height: size.height, image: grab(view), params: view.cameraParams };
            for (const [key, map] of [["black", "night-black.png"], ["white", "clouds-full.png"]]) {
                view.dayMap = fixture(map);
                result[key] = grab(view);
            }
            view.destroy();
            return result;
        }

        // The pixel at (x, y) that a map of the given light (three channels, 0..1) shows there: the shader
        // draws pow(light, 1.12), scaled and offset by terms that the black and the white map give.
        function shaded(r, x, y, light) {
            const b = rgb(r.black, x, y).map(linear), w = rgb(r.white, x, y).map(linear);
            return light.map((l, c) => encoded(b[c] + (w[c] - b[c]) * Math.pow(l, 1.12)));
        }

        // The level of detail and the tap count of a map mapWidth texels wide at the ground point P (unit
        // vector): the rule of docs/renderer.md "Filtering" on a footprint taken from projectToScreen().
        // nearJump: a slightly other footprint would take another tap count, so the level jumps.
        function footprint(r, P, mapWidth) {
            const cosLat = Math.max(Math.hypot(P.x, P.z), 1e-6);
            // The unit vectors east and north at P (latLonToVec: y = north pole, longitude 90° E at −z).
            const e = { x: P.z / cosLat, y: 0, z: -P.x / cosLat }, h = 1e-4;
            const n = { x: -P.y * P.x / cosLat, y: cosLat, z: -P.y * P.z / cosLat };
            const at = (axis, step) => Camera.projectToScreen({ x: P.x + axis.x * step, y: P.y + axis.y * step, z: P.z + axis.z * step },
                r.params, r.width, r.height);
            const across = (axis) => {
                const a = at(axis, h), b = at(axis, -h);
                return { x: (a.x - b.x) / (2 * h), y: (a.y - b.y) / (2 * h) };
            };
            const E = across(e), N = across(n);
            const det = E.x * N.y - E.y * N.x;
            // Radians eastwards and northwards per pixel along x and along y, then texels.
            const texelsE = mapWidth / (2 * Math.PI) / cosLat * Math.min(1, 4 * cosLat), texelsN = mapWidth / 2 / Math.PI;
            const lenX = Math.hypot(N.y / det * texelsE, -E.y / det * texelsN);
            const lenY = Math.hypot(-N.x / det * texelsE, E.x / det * texelsN);
            const major = Math.max(lenX, lenY), minor = Math.min(lenX, lenY), stretch = major / minor - 0.25;
            const taps = Math.min(4, Math.max(1, Math.ceil(stretch)));
            return { lod: Math.log2(Math.max(major / taps, minor)), taps: taps,
                nearJump: stretch > 0.95 && stretch < 3.05 && Math.abs(stretch - Math.round(stretch)) < 0.05 };
        }

        // The light of levels.ktx at a level of detail: the linear mix of the two nearest levels.
        function levelLight(lod) {
            const clamped = Math.max(0, Math.min(levelColours.length - 1, lod)), l = Math.floor(clamped), f = clamped - l;
            const above = levelColours[Math.min(l + 1, levelColours.length - 1)];
            return levelColours[l].map((v, c) => v * (1 - f) + above[c] * f);
        }

        // The point of the unit sphere at the centre of pixel (x, y).
        function groundPoint(r, x, y) {
            const g = Camera.frameGeometry(r.params, r.width, r.height), b = Camera.cameraBasis(r.params), p = b.position;
            const h = (x + 0.5 - g.centerX) / g.focal, v = -(y + 0.5 - g.centerY) / g.focal;
            const q = { x: b.forward.x + h * b.right.x + v * b.up.x, y: b.forward.y + h * b.right.y + v * b.up.y,
                z: b.forward.z + h * b.right.z + v * b.up.z };
            const l = Math.hypot(q.x, q.y, q.z), along = -(p.x * q.x + p.y * q.y + p.z * q.z) / l;
            const t = (along - Math.sqrt(along * along - (p.x * p.x + p.y * p.y + p.z * p.z) + 1)) / l;
            return { x: p.x + t * q.x, y: p.y + t * q.y, z: p.z + t * q.z };
        }

        // Compares the pixel that shows the place with the levels its footprint selects; null where the place is
        // not well inside the frame and the globe or where the level is ambiguous, else { off, lod, text }.
        function checkLevel(r, lat, lon) {
            const place = Astronomy.latLonToVec(lat, lon), p = Camera.cameraBasis(r.params).position;
            const V = { x: p.x - place.x, y: p.y - place.y, z: p.z - place.z };
            if ((place.x * V.x + place.y * V.y + place.z * V.z) / Math.hypot(V.x, V.y, V.z) < Math.cos(60 * deg))
                return null;
            const s = Camera.projectToScreen(place, r.params, r.width, r.height);
            if (!s.inFront || s.x < 1 || s.y < 1 || s.x >= r.width - 1 || s.y >= r.height - 1)
                return null;
            const x = Math.floor(s.x), y = Math.floor(s.y), f = footprint(r, groundPoint(r, x, y), levelsWidth);
            if (f.nearJump)
                return null;
            const drawn = rgb(r.image, x, y), expected = shaded(r, x, y, levelLight(f.lod));
            const off = Math.max(...drawn.map((v, c) => Math.abs(v - expected[c])));
            return { off: off, lod: f.lod, text: "level " + f.lod.toFixed(2) + ", " + f.taps + " taps: drawn " + drawn + ", expected "
                + expected.map(v => v.toFixed(0)) };
        }

        // --- Loading ------------------------------------------------------------------

        function test_shippedMapsLoad() {
            const view = create(small[0], { time: dayTime, view: "wholeEarth" });
            verify(view.dayMap.toString().endsWith("/contents/textures/day.ktx"));
            verify(view.nightMap.toString().endsWith("/contents/textures/night-linear.ktx"));
            grab(view);
            for (const name of ["dayMapImage", "nightMapImage"]) {
                const image = findChild(view, name);
                compare(image.status, Image.Ready, name);
                compare(image.sourceSize, Qt.size(8192, 6144), name);
            }
        }

        // --- Level selection and the levels' borders ------------------------------------

        // The camera stands over the equator, its ground point in the frame's centre.
        function test_levelBelowCamera_data() {
            const rows = [];
            for (const c of [{ name: "far", props: { view: "farOut" }, min: 2, max: 6 }, { name: "middle", props: { view: "wholeEarth" }, min: 1, max: 2 },
                    { name: "close", props: { view: "wholeEarth", zoom: 4 }, min: -99, max: 0 }])
                for (const o of small)
                    rows.push({ tag: c.name + "-" + o.name, c: c, size: o });
            return rows;
        }

        function test_levelBelowCamera(data) {
            const lon = 13;
            const r = calibrated(data.size, "levels.ktx", Object.assign({ lat: 0, lon: lon }, data.c.props, { time: noonAt(lon + 6) }));
            const c = checkLevel(r, 0, lon);
            verify(c !== null, "the ground below the camera is in view");
            console.log(data.tag + ": " + c.text);
            verify(c.lod >= data.c.min && c.lod <= data.c.max, "the view takes level " + c.lod);
            verify(c.off <= 3, c.text);
        }

        // Places along the ±180° meridian and around the south pole. In the middle view they lie at levels
        // between 1 and 3, whose rectangles border on each other and on the unused rest; in the close views,
        // zoomed so far that the whole frame is magnified, only level 0's colour may show.
        function test_levelBorders_data() {
            const rows = [];
            for (const o of small) {
                rows.push({ tag: "middle-" + o.name, size: o, props: { view: "wholeEarth", zoom: 0.75, lat: -55, lon: 173 }, close: false });
                rows.push({ tag: "close-meridian-" + o.name, size: o, props: { view: "wholeEarth", zoom: 5, lat: -10, lon: 178 }, close: true });
                rows.push({ tag: "close-south-pole-" + o.name, size: o, props: { view: "wholeEarth", zoom: 5, lat: -87, lon: 173 }, close: true });
            }
            return rows;
        }

        function test_levelBorders(data) {
            const r = calibrated(data.size, "levels.ktx", Object.assign({ time: noonAt(173) }, data.props));
            const places = [];
            for (let lat = -84; lat <= 20; lat += data.close ? 0.25 : 1)
                for (const off of [-1.5, -0.7, -0.35, -0.1, 0.1, 0.35, 0.7, 1.5])
                    places.push([lat, 180 + off]);
            for (const lat of [-89.95, -89.6, -89, -88, -86.5])
                for (let lon = -180; lon < 180; lon += 15)
                    places.push([lat, lon]);
            let count = 0, low = 99, high = -99, worst = null;
            for (const [lat, lon] of places) {
                const c = checkLevel(r, lat, lon);
                if (c === null)
                    continue;
                ++count;
                low = Math.min(low, c.lod);
                high = Math.max(high, c.lod);
                if (worst === null || c.off > worst.off)
                    worst = Object.assign({ place: lat + ", " + lon }, c);
            }
            console.log(data.tag + ": " + count + " places, levels " + low.toFixed(2) + " to " + high.toFixed(2) + ", largest difference "
                + worst.off.toFixed(1) + " at " + worst.place + ": " + worst.text);
            verify(count >= 40, "only " + count + " places in view");
            verify(data.close ? high <= 0 : low >= 1 && high <= 3, "levels " + low + " to " + high);
            verify(worst.off <= 4, worst.place + ": " + worst.text);
        }

        // --- The ±180° meridian where the map is magnified -------------------------------

        // seam.ktx has 256 texels round the globe, so in this view one texel spans many pixels and a texel column
        // that is repeated instead of continued across the meridian shows as a flat strip and a step (of 13
        // brightness levels with a shader that clamps at the map's edge; 1 is the slope's own).
        function test_meridianSlope_data() {
            return small.map(o => ({ tag: o.name, size: o }));
        }

        function test_meridianSlope(data) {
            const view = create(data.size, plain("seam.ktx", { view: "wholeEarth", zoom: 4, lat: 4, lon: 179.3, time: noonAt(179.3) }));
            const image = grab(view), texel = 360 / 256;
            const column = (lon) => Camera.latLonToScreen(4, lon, view.cameraParams, data.size.width, data.size.height).x;
            const y = Math.floor(data.size.height / 2) + 3;
            // The largest step between neighbouring pixels from the longitude a to b.
            const largestStep = (a, b) => {
                let step = 0;
                for (let x = Math.ceil(column(a)); x < Math.floor(column(b)); ++x)
                    step = Math.max(step, Math.abs(image.green(x + 1, y) - image.green(x, y)));
                return step;
            };
            verify(column(180 - 3.5 * texel) >= 0 && column(180 + 3.5 * texel) < data.size.width, "the slope is in view");
            const texelPixels = (column(180 + texel) - column(180 - texel)) / 2;
            const west = Math.floor(column(180 - 3 * texel)), east = Math.floor(column(180 + 3 * texel));
            verify(image.green(east, y) - image.green(west, y) >= 40, "the map rises across the meridian");
            const meridian = largestStep(180 - texel, 180 + texel);
            const control = Math.max(largestStep(180 - 3.5 * texel, 180 - texel), largestStep(180 + texel, 180 + 3.5 * texel));
            console.log(data.tag + ": " + texelPixels.toFixed(1) + " pixels per texel, largest step at the meridian " + meridian
                + ", elsewhere on the slope " + control);
            verify(texelPixels >= 6, "the map is magnified");
            verify(meridian <= control, "a step of " + meridian + " at the meridian, elsewhere at most " + control);
        }

        // --- A map that changes between a pyramid and an ordinary picture -----------------

        function test_mapChange_data() {
            return small.map(o => ({ tag: o.name, size: o }));
        }

        function test_mapChange(data) {
            // Near the terminator, so that the day and the night map both show.
            const props = (day, night) => plain(day, { view: "wholeEarth", lat: 10, lon: 13, time: noonAt(-75), nightMap: night });
            const night = Qt.resolvedUrl("../../build/package/contents/textures/night-linear.ktx").toString(), grey = fixture("night-grey.png");
            const fresh = (day, nightMap) => {
                const view = create(data.size, props(day, nightMap));
                const image = grab(view);
                view.destroy();
                return image;
            };
            const same = (a, b) => {
                for (let y = 0; y < data.size.height; ++y)
                    for (let x = 0; x < data.size.width; ++x)
                        if (a.pixel(x, y) !== b.pixel(x, y))
                            return false;
                return true;
            };
            const both = fresh("levels.ktx", night), dayOnly = fresh("levels.ktx", grey), nightOnly = fresh("quadrants.png", night);
            verify(!same(both, dayOnly) && !same(both, nightOnly) && !same(dayOnly, nightOnly), "the maps show");
            const view = create(data.size, props("levels.ktx", night));
            verify(same(grab(view), both), "two pyramids");
            view.dayMap = fixture("quadrants.png");
            verify(same(grab(view), nightOnly), "the day map changed to an ordinary picture");
            view.nightMap = grey;
            view.dayMap = fixture("levels.ktx");
            verify(same(grab(view), dayOnly), "the day map back to a pyramid, the night map changed to an ordinary picture");
            view.nightMap = night;
            verify(same(grab(view), both), "two pyramids again");
        }

        // --- City lights at small globe sizes ----------------------------------------------

        // The root-mean-square difference (of 255, every third pixel in x and y, three channels) over the globe's
        // disc between the shipped night map and night-level0.png. Measured on llvmpipe, the same in both
        // orientations: 1.49 in Far Out and 1.61 in Whole Earth; with a shader that samples level 0 alone, 10.8
        // and 7.0.
        readonly property var lightsBound: ({ farOut: 4, wholeEarth: 4 })

        function test_lightsDoNotAlias_data() {
            const rows = [];
            for (const view of ["farOut", "wholeEarth"])
                for (const o of large)
                    rows.push({ tag: view + "-" + o.name, view: view, size: o });
            return rows;
        }

        function test_lightsDoNotAlias(data) {
            const view = create(data.size, { time: "2026-12-21T23:00:00Z", view: data.view, lat: 36.3, lon: 12.7 });
            const pyramid = grab(view);
            view.nightMap = fixture("night-level0.png");
            const mipmapped = grab(view);
            const disc = Camera.globeScreenRect(view.cameraParams, data.size.width, data.size.height, 1);
            const cx = disc.x + disc.width / 2, cy = disc.y + disc.height / 2, radius = Math.min(disc.width, disc.height) / 2 - 1;
            let sum = 0, count = 0;
            for (let y = Math.ceil(cy - radius); y < cy + radius; y += 3) {
                const half = Math.sqrt(Math.max(0, radius * radius - (y - cy) * (y - cy)));
                for (let x = Math.ceil(cx - half); x < cx + half; x += 3) {
                    const a = rgb(pyramid, x, y), b = rgb(mipmapped, x, y);
                    for (let c = 0; c < 3; ++c)
                        sum += (a[c] - b[c]) * (a[c] - b[c]);
                    count += 3;
                }
            }
            const rms = Math.sqrt(sum / count);
            console.log(data.tag + ": root-mean-square difference " + rms.toFixed(2) + " over " + count / 3 + " pixels");
            verify(count > 100000, "only " + count / 3 + " globe pixels");
            verify(rms <= lightsBound[data.view], "root-mean-square difference " + rms);
        }

        // --- Water smaller than a pixel ----------------------------------------------------

        // The camera of a view of the ground below it, under the Sun, at a place on the equator or near it, where a map mapWidth
        // texels wide has that many texels a pixel.
        function fromAbove(size, lat, lon, mapWidth, texels) {
            const tanHalf = Math.tan(15 * deg), focal = Math.min(size.width, size.height) / 2 / tanHalf;
            const distance = 1 + focal * 2 * Math.PI * texels / mapWidth;
            return { view: "wholeEarth", tilt: 0, zoom: 1 / Math.sqrt(distance * distance - 1) / tanHalf, lat: lat, lon: lon, time: noonAt(lon) };
        }

        // Views of the ground below the camera, under the Sun, at a place on the equator or near it, where a map mapWidth
        // texels wide has that many texels a pixel: grabs with the water map given, with none and with water everywhere.
        function waterViews(size, water, dayMap, lat, lon, mapWidth, texels) {
            const view = create(size, plain(dayMap, fromAbove(size, lat, lon, mapWidth, texels)));
            const result = { width: size.width, height: size.height, params: view.cameraParams };
            for (const [key, map] of [["image", water], ["dry", "dry.ktx"], ["sea", "sea.ktx"]]) {
                view.normalSpecularMap = fixture(map);
                result[key] = grab(view);
            }
            view.destroy();
            return result;
        }

        // The share of the full glint at a pixel, of linear light.
        function waterShare(r, x, y) {
            const sum = image => rgb(image, x, y).map(linear).reduce((a, b) => a + b);
            const none = sum(r.dry);
            return (sum(r.image) - none) / (sum(r.sea) - none);
        }

        // The river's reflection over 28° of longitude, each pixel by the ground it covers, against the river's area. And no
        // pixel glints much more than by the share of it that the river can fill, so that the river does not break into beads.
        function test_river_data() {
            const rows = [];
            for (const texels of [1, 2, 4])
                for (const o of small)
                    rows.push({ tag: texels + "-texels-a-pixel-" + o.name, texels: texels, size: o });
            return rows;
        }

        function test_river(data) {
            const mapWidth = 1024, slope = 0.37, reach = 14, texel = 2 * Math.PI / mapWidth;   // tests/render/water-fixtures.mjs
            const r = waterViews(data.size, "river.ktx", "detail/base-forest.png", 0, 0, mapWidth, data.texels);
            const below = footprint(r, groundPoint(r, data.size.width / 2, data.size.height / 2), mapWidth);
            verify(Math.abs(Math.pow(2, below.lod) - data.texels) < 0.05, "the ground below the camera has " + Math.pow(2, below.lod) + " texels a pixel");
            const middle = groundPoint(r, data.size.width / 2 - 0.5, data.size.height / 2 - 0.5);
            verify(Math.hypot(middle.y, middle.z) < 0.001, "the river's place is in the middle of the view");
            const inside = P => Math.abs(Math.atan2(-P.z, P.x)) < reach * deg && Math.abs(Math.asin(P.y)) < 10 * deg;
            let glint = 0, pixels = 0, brightest = 0;
            for (let y = 0; y < data.size.height; ++y) {
                for (let x = 0; x < data.size.width; ++x) {
                    const radius = Math.hypot(x + 0.5 - data.size.width / 2, y + 0.5 - data.size.height / 2);
                    if (radius > 0.3 * mapWidth / (2 * Math.PI * data.texels))
                        continue;
                    const P = groundPoint(r, x, y);
                    if (!inside(P))
                        continue;
                    const west = groundPoint(r, x - 0.5, y), east = groundPoint(r, x + 0.5, y), north = groundPoint(r, x, y - 0.5), south = groundPoint(r, x, y + 0.5);
                    const a = { x: east.x - west.x, y: east.y - west.y, z: east.z - west.z }, b = { x: south.x - north.x, y: south.y - north.y, z: south.z - north.z };
                    const share = waterShare(r, x, y);
                    ++pixels;
                    brightest = Math.max(brightest, share);
                    glint += share * Math.hypot(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x);
                }
            }
            // A meridian cuts the river over one texel times hypot(1, slope); it runs from the equator by slope.
            let area = 0;
            for (let lon = -reach + 0.05; lon < reach; lon += 0.1)
                area += 0.1 * deg * texel * Math.hypot(1, slope) * Math.cos(slope * lon * deg);
            console.log(data.tag + ": " + pixels + " pixels, brightest " + brightest.toFixed(2) + ", the glint is " + (glint / area).toFixed(3) + " of the river's area");
            verify(Math.abs(glint / area - 1) <= 0.15, "the glint is " + glint / area + " of the river's area");
            verify(brightest <= 1 / data.texels + 0.2, "a pixel glints by " + brightest + ", the river fills at most " + 1 / data.texels);
        }

        // An island of 2×2 texels of the day map in blue sea, in the middle of a pixel of 3×3 or 4×4 of them. The colour of such a
        // pixel is blue as a whole; the glint is that of the sea in it.
        function test_island_data() {
            const rows = [];
            for (const texels of [3, 4])
                for (const o of small)
                    rows.push({ tag: texels + "-texels-a-pixel-" + o.name, texels: texels, size: o });
            return rows;
        }

        function test_island(data) {
            // An odd size puts the ground below the camera into the middle of a pixel.
            const size = { width: data.size.width + 1, height: data.size.height + 1 }, x = data.size.width / 2, y = data.size.height / 2;
            const r = waterViews(size, "island.ktx", "island-day.png", -90 / 128, 90 / 128, 1024, data.texels);
            const texels = Math.pow(2, footprint(r, groundPoint(r, x, y), 1024).lod), sea = 1 - 4 / (texels * texels);
            const share = waterShare(r, x, y), beside = waterShare(r, x + 4, y);
            console.log(data.tag + ": " + texels.toFixed(2) + " texels a pixel, sea in the pixel " + sea.toFixed(2) + ", glint " + share.toFixed(2)
                + ", of the open sea " + beside.toFixed(2));
            verify(beside > 0.97, "the sea beside the island glints by " + beside);
            verify(Math.abs(share - sea) <= 0.2, "the island's pixel glints by " + share + ", the sea in it is " + sea);
        }

        // Forest with a column of dark green texels without any red, whose hue is that of the sea, beside a little water, enlarged to
        // 10 pixels a texel. The map gives the ground a small share of the glint, the colour none.
        function test_greenColumn_data() {
            return small.map(o => ({ tag: o.name, size: o }));
        }

        function test_greenColumn(data) {
            const r = waterViews(data.size, "third.png", "green-column-day.png", 0, 180 / 1024, 1024, 0.1);
            const t = 2 * (84 / 255 - 0.25), map = t * t * (3 - 2 * t);
            const column = Camera.latLonToScreen(0, 180 / 1024, r.params, data.size.width, data.size.height).x;
            let brightest = 0, pixels = 0;
            for (let y = 0; y < data.size.height; ++y) {
                for (let x = Math.floor(column) - 15; x <= Math.floor(column) + 15; ++x) {
                    ++pixels;
                    brightest = Math.max(brightest, waterShare(r, x, y));
                }
            }
            console.log(data.tag + ": " + pixels + " pixels, the brightest glints by " + brightest.toFixed(2) + ", the map gives " + map.toFixed(2));
            verify(brightest <= map + 0.1, "green ground glints by " + brightest + ", the map gives " + map);
        }

        // Glinting water south of a wavy shore and snow north of it (tests/render/water-fixtures.mjs). In the strip of 3 texels of the
        // day map on both sides of the shore every pixel is compared with the same pixel of a view with the water alone, all
        // glinting, and of one with the snow alone.
        function test_snowyShore_data() {
            const rows = [];
            for (const water of ["brown", "blue"])
                for (const texels of [0.25, 1, 2, 4])
                    for (const o of small)
                        rows.push({ tag: water + "-" + texels + "-texels-a-pixel-" + o.name, water: water, texels: texels, size: o });
            return rows;
        }

        function test_snowyShore(data) {
            const mapWidth = 1024, degrees = 360 / mapWidth, size = data.size;
            const view = create(size, plain("snowy-" + data.water + "-day.ktx", Object.assign(fromAbove(size, 0, 0, mapWidth, data.texels),
                { normalSpecularMap: fixture("snowy-shore.ktx") })));
            const shore = grab(view), params = view.cameraParams, r = { params: params, width: size.width, height: size.height };
            view.dayMap = fixture("snowy-" + data.water + "-water.png");
            view.normalSpecularMap = fixture("sea.ktx");
            const water = grab(view);
            view.dayMap = fixture("snow.png");
            view.normalSpecularMap = fixture("dry.ktx");
            const snow = grab(view);
            const light = (image, x, y) => rgb(image, x, y).map(linear).reduce((a, b) => a + b);
            let pixels = 0, darkest = 9, brightest = 0;
            for (let y = 0; y < size.height; ++y) {
                for (let x = 0; x < size.width; ++x) {
                    // The middle of the picture, where a pixel holds about the texels named.
                    if (Math.hypot(x + 0.5 - size.width / 2, y + 0.5 - size.height / 2) > 0.25 * mapWidth / (2 * Math.PI * data.texels))
                        continue;
                    const P = groundPoint(r, x, y), lon = Math.atan2(-P.z, P.x) / deg, lat = Math.asin(P.y) / deg;
                    const slope = 4 * 9 * deg * Math.cos(9 * lon * deg), texels = (lat - 4 * Math.sin(9 * lon * deg)) / Math.hypot(1, slope) / degrees;
                    if (Math.abs(texels) > 3)
                        continue;
                    const a = light(water, x, y), b = light(snow, x, y), drawn = light(shore, x, y);
                    if (a < b / 2)   // too little glint
                        continue;
                    ++pixels;
                    darkest = Math.min(darkest, drawn / Math.min(a, b));
                    brightest = Math.max(brightest, drawn / Math.max(a, b));
                }
            }
            console.log(data.tag + ": " + pixels + " pixels, the darkest has " + darkest.toFixed(2) + " of the darker side, the brightest "
                + brightest.toFixed(2) + " of the brighter side");
            verify(pixels >= 10, "only " + pixels + " pixels with a glint at the shore");
            verify(darkest >= 0.75, "a dark line: " + darkest);
            verify(brightest <= 1.1, "a bright line: " + brightest);
        }

        // Cuts through shores of snow and ice on the shipped maps, from one place to another, in views with the Sun's reflection on
        // the water beside them: every pixel has at least the share `least` of the light of the darker end. One end is water,
        // which is dark without its glint. The limits lie 5 points below the measured shares.
        function test_shippedShores_data() {
            const april = "2026-04-15T12:00:00Z", june = "2026-06-21T12:00:00Z", december = "2026-12-21T12:00:00Z", rows = [];
            // A camera beyond the shore as the Sun sees it, which stands over the longitude sunLon.
            const towards = (lat, lon, heading, noon, sunLon) => ({ time: noonAt(sunLon, noon), view: "wholeEarth", lat: lat, lon: lon, zoom: 6, pitch: 45, heading: heading, tilt: 0 });
            for (const c of [
                { name: "ob", from: [70.03, 73.3], to: [70.03, 73.95], least: 0.68, view: towards(80, 74, 180, april, 74) },
                { name: "filchner-ronne", from: [-77, -47], to: [-78.2, -47], least: 0.78, view: Object.assign(towards(-89, -48, 0, december, -48), { zoom: 5, pitch: 40 }) },
                { name: "lena-delta", from: [73.4, 122.59], to: [73.4, 123.81], least: 0.72, view: towards(83.4, 123.2, 180, april, 123.2) },
                { name: "svalbard", from: [79.7, 25.4], to: [79.7, 28.18], least: 0.76, view: towards(89.7, 27.2, 180, june, 27.2) },
                { name: "north-greenland", from: [81.8, -35.63], to: [81.8, -33.17], least: 0.95, view: towards(88.2, 145.6, 0, june, -34.4) }
            ])
                for (const o of medium)
                    rows.push({ tag: c.name + "-" + o.name, cut: c, size: o });
            return rows;
        }

        function test_shippedShores(data) {
            const c = data.cut, view = create(data.size, c.view), image = grab(view), params = view.cameraParams;
            view.normalSpecularMap = fixture("no-ocean.ktx");
            const dry = grab(view), light = (picture, p) => rgb(picture, Math.floor(p.x), Math.floor(p.y)).map(linear).reduce((a, b) => a + b);
            const points = [], count = 200;
            for (let i = 0; i <= count; ++i) {
                const p = Camera.latLonToScreen(c.from[0] + (c.to[0] - c.from[0]) * i / count, c.from[1] + (c.to[1] - c.from[1]) * i / count,
                    params, data.size.width, data.size.height);
                verify(p.x >= 0 && p.x < data.size.width && p.y >= 0 && p.y < data.size.height, "the cut is not in view");
                points.push(p);
            }
            const P = groundPoint({ params: params, width: data.size.width, height: data.size.height }, points[count / 2].x, points[count / 2].y);
            const texels = Math.pow(2, footprint({ params: params, width: data.size.width, height: data.size.height }, P, 8192).lod);
            const drawn = points.map(p => light(image, p)), ends = [drawn[0], drawn[count]], darkest = Math.min(...drawn) / Math.min(...ends);
            const glint = Math.max(drawn[0] / light(dry, points[0]), drawn[count] / light(dry, points[count]));
            console.log(data.tag + ": " + texels.toFixed(2) + " texels a pixel, " + Math.hypot(points[0].x - points[count].x, points[0].y - points[count].y).toFixed(0)
                + " pixels long, light at the ends " + ends.map(v => v.toFixed(2)) + ", the darkest pixel has " + darkest.toFixed(2)
                + " of the darker end, the water " + glint.toFixed(1) + " times its light without a glint");
            verify(texels < 1, "the ground has " + texels + " texels a pixel");
            verify(glint > 3, "no glint at the water's end");
            verify(darkest >= c.least, "a dark line: " + darkest);
        }

        // --- Reference cases --------------------------------------------------------------

        function test_reference_data() {
            const summer = "2026-06-21T11:00:00Z", rows = [];
            for (const c of [
                { name: "maps-close-up-day", time: summer, view: "closeUp", lat: 25, lon: 13 },
                { name: "maps-horizon-day", time: summer, view: "horizon", lat: 36, lon: 13 },
                { name: "maps-side-view-day", time: summer, view: "sideView", lat: 42, lon: 13 },
                { name: "maps-close-up-night", time: "2026-12-21T23:00:00Z", view: "closeUp", lat: 25, lon: 9 }
            ])
                for (const o of medium)
                    rows.push({ tag: c.name + "-" + o.name, c: c, size: o });
            return rows;
        }

        function test_reference(data) {
            const c = data.c, view = create(data.size, { time: c.time, view: c.view, lat: c.lat, lon: c.lon });
            const image = grab(view);
            image.save(localPath("../../build/render/" + data.tag + ".png"));
        }
    }
}
