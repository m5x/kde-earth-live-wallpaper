// SPDX-License-Identifier: MIT
// Headless render tests of the Sun shown instead of the Earth (EarthView.body "sun",
// shaders/sun.frag), every case in a 16:9 landscape (320×180) and a 9:16 portrait (180×320) frame,
// the motion "fixed" over the Sun's place (0, 0), the clock standing still at 2026-03-20 12:00 UTC,
// cloud mode "off" and the night sky off unless a case turns it on:
// - reference cases, saved as build/render/sun-<case>-<orientation>.png for tools/render-test.sh to
//   compare against tests/render/reference/: Whole Earth and Close-up;
// - assertions on rendered pixels, each position computed here from camera.mjs as the shader
//   computes it (the view ray's closest approach to the Sun's centre in the camera's right and up
//   axes, in solar radii): the limb darkening, the corona above black and fading outwards and black
//   beyond 3.2 radii, the granulation's phase from the instant (the disc changes over 600 s, the
//   corona does not), the disc hiding the night sky (always "day": no Milky Way map), every built-in
//   view rendering, no Earth or body map held, and a picture of the disc (sunImage, fixtures written
//   by tools/render-test.sh into build/render/fixtures/) replacing the procedural disc in the same
//   item while the corona stays: its disc found by the limb rule (sunimage.mjs, SDO's geometry in
//   sdo-disc.png), north up and not mirrored, the caption rows below the disc never sampled, and the
//   procedural frame for a picture without a plausible disc (sdo-nodisc.png);
// - reference cases of the SDO-like picture, saved as build/render/sun-image-<case>-<orientation>.png.
import QtQuick
import QtTest
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/bodylook.mjs" as BodyLook

// TestCase itself is invisible, so the views under test are parented to this visible root,
// which is large enough for both orientations.
Item {
    id: root

    width: 320
    height: 320

    TestCase {
        id: testCase

        name: "Sun"
        when: windowShown

        readonly property var orientations: [
            { name: "landscape", width: 320, height: 180 },
            { name: "portrait", width: 180, height: 320 }
        ]
        readonly property string instant: "2026-03-20T12:00:00Z"
        readonly property int blackMax: 2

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

        function add(a, b) {
            return { x: a.x + b.x, y: a.y + b.y, z: a.z + b.z };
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

        // Creates an EarthView showing the Sun, of the given size and properties, without waiting for
        // it; props.time (ISO text) is the instant shown, the clock standing still.
        function create(props, size) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            frameSpy.target = root.Window.window;
            const initial = Object.assign({ width: size.width, height: size.height, body: "sun", motion: "fixed", timeScale: 0,
                cloudMode: "off", nightSky: false, lat: 0, lon: 0, time: instant }, props);
            initial.clockStart = new Date(initial.time).getTime();
            delete initial.time;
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

        // Waits until the view's night sky is drawn (on) or unloaded.
        function waitSky(view) {
            if (view.nightSky)
                tryVerify(() => findChild(view, "nightSky") !== null && findChild(view, "nightSky").ready, 30000,
                    "the night sky did not become ready");
            else
                tryVerify(() => findChild(view, "nightSky") === null, 5000, "the night sky is still loaded");
        }

        // Renders the view and grabs it: { view, image, params, width, height }.
        function render(props, size) {
            const view = create(props, size);
            tryVerify(() => view.ready, 30000, "the view did not become ready");
            const effect = findChild(view, "sunEffect");
            verify(effect.visible, "sunEffect is shown");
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

        // The shader's disc coordinate of the pixel centre (x + 0.5, y + 0.5): the view ray's closest
        // approach to the centre (the camera's position for a ray pointing away) in the camera's right
        // and up axes; its length r in solar radii.
        function discAt(r, x, y) {
            const basis = Camera.cameraBasis(r.params);
            const frame = Camera.frameGeometry(r.params, r.width, r.height);
            const a = (x + 0.5 - frame.centerX) / frame.focal, b = (frame.centerY - (y + 0.5)) / frame.focal;
            const d = norm(add(basis.forward, add(scale(basis.right, a), scale(basis.up, b))));
            const tca = -dot(basis.position, d);
            const closest = add(basis.position, scale(d, Math.max(tca, 0)));
            const u = dot(closest, basis.right), v = dot(closest, basis.up);
            return { u: u, v: v, r: Math.hypot(u, v) };
        }

        // The pixel whose disc radius is nearest target (scanning every pixel).
        function pixelAtRadius(r, target) {
            let best = null, bestErr = Infinity;
            for (let y = 0; y < r.height; ++y) {
                for (let x = 0; x < r.width; ++x) {
                    const err = Math.abs(discAt(r, x, y).r - target);
                    if (err < bestErr) {
                        bestErr = err;
                        best = { x: x, y: y };
                    }
                }
            }
            return best;
        }

        function luminance(img, x, y) {
            return 0.2126 * img.red(x, y) + 0.7152 * img.green(x, y) + 0.0722 * img.blue(x, y);
        }

        function maxChannel(img, x, y) {
            return Math.max(img.red(x, y), img.green(x, y), img.blue(x, y));
        }

        function maxDiff(a, b, x, y) {
            return Math.max(Math.abs(a.red(x, y) - b.red(x, y)), Math.abs(a.green(x, y) - b.green(x, y)),
                Math.abs(a.blue(x, y) - b.blue(x, y)));
        }

        function srgbToLinear(c) {
            return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
        }

        function linearToSrgb(c) {
            const x = Math.min(1, Math.max(0, c));
            return x <= 0.0031308 ? x * 12.92 : 1.055 * Math.pow(x, 1 / 2.4) - 0.055;
        }

        // --- References ----------------------------------------------------------------

        function test_reference_data() {
            const rows = [];
            for (const c of [{ tag: "whole-earth", view: "wholeEarth" }, { tag: "close-up", view: "closeUp" }]) {
                for (const o of orientations)
                    rows.push({ tag: c.tag + "-" + o.name, view: c.view, size: o });
            }
            return rows;
        }

        function test_reference(data) {
            const r = render({ view: data.view }, data.size);
            compare(r.view.shownBody, "sun");
            compare(findChild(r.view, "sunEffect").hasImage, 0, "the procedural disc");
            r.image.save(localPath("../../build/render/sun-" + data.tag + ".png"));
        }

        // --- The disc and the corona ------------------------------------------------------

        function test_limbAndCorona_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // The centre of the disc brighter than a pixel at 0.9 radii (limb darkening); just outside the
        // disc the corona above black, fading through 1.3 radii (still above black) to 2 radii (with
        // upstream's alpha over black about one level); beyond 3.2 radii black.
        function test_limbAndCorona(data) {
            const r = render({ view: "wholeEarth" }, data.size);
            const centre = Camera.projectToScreen({ x: 0, y: 0, z: 0 }, r.params, r.width, r.height);
            verify(centre.inFront && centre.x > 2 && centre.x < r.width - 2 && centre.y > 2 && centre.y < r.height - 2,
                "the centre is in frame");
            const cx = Math.floor(centre.x), cy = Math.floor(centre.y);
            verify(discAt(r, cx, cy).r < 0.05, "the centre pixel is at the disc's centre: " + discAt(r, cx, cy).r);
            const limb = pixelAtRadius(r, 0.9), corona = pixelAtRadius(r, 1.06), middle = pixelAtRadius(r, 1.3),
                outer = pixelAtRadius(r, 2);
            verify(Math.abs(discAt(r, outer.x, outer.y).r - 2) < 0.05, "2 radii are in frame");
            const values = {
                centre: luminance(r.image, cx, cy), limb: luminance(r.image, limb.x, limb.y),
                corona: luminance(r.image, corona.x, corona.y), middle: luminance(r.image, middle.x, middle.y),
                outer: luminance(r.image, outer.x, outer.y)
            };
            console.log("sun: " + data.tag + " luminance " + JSON.stringify(values));
            verify(values.centre > values.limb + 20, "limb darkening: centre " + values.centre + ", 0.9 radii " + values.limb);
            verify(maxChannel(r.image, corona.x, corona.y) > 40, "the corona just outside the disc is lit");
            verify(maxChannel(r.image, middle.x, middle.y) > blackMax, "the corona is above black at 1.3 radii");
            verify(values.corona > values.middle && values.middle > values.outer, "the corona fades outwards");
            // The disc is yellow-white at the centre and orange at the limb (upstream's colours).
            verify(r.image.red(cx, cy) > r.image.blue(cx, cy) + 100, "a warm centre");
            let beyond = 0;
            for (let y = 0; y < r.height; ++y) {
                for (let x = 0; x < r.width; ++x) {
                    if (discAt(r, x, y).r > 3.25) {
                        beyond += 1;
                        verify(maxChannel(r.image, x, y) <= blackMax, "black beyond 3.2 radii at " + x + "," + y);
                    }
                }
            }
            console.log("sun: " + data.tag + " " + beyond + " pixels beyond 3.2 radii");
        }

        function test_phaseFromTheInstant_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // Two instants 600 s apart: the granulation differs in the disc, the corona is the same.
        function test_phaseFromTheInstant(data) {
            const a = render({ view: "closeUp" }, data.size);
            const scheduler = findChild(a.view, "redrawScheduler");
            compare(findChild(a.view, "sunEffect").phase, BodyLook.sunPhase(scheduler.timeMs));
            const later = new Date(instant).getTime() + 600000;
            a.view.clockStart = later;
            tryVerify(() => scheduler.timeMs === later, 5000, "the view shows the later instant");
            compare(findChild(a.view, "sunEffect").phase, BodyLook.sunPhase(later));
            const b = grabView(a.view, data.size);
            let discDiffering = 0, coronaDiffering = 0, disc = 0, corona = 0;
            for (let y = 0; y < a.height; ++y) {
                for (let x = 0; x < a.width; ++x) {
                    const r = discAt(a, x, y).r;
                    const d = maxDiff(a.image, b.image, x, y);
                    if (r < 0.99) {
                        disc += 1;
                        if (d > 0)
                            discDiffering += 1;
                    } else if (r > 1.01) {
                        corona += 1;
                        if (d > 0)
                            coronaDiffering += 1;
                    }
                }
            }
            console.log("sun: " + data.tag + " over 600 s " + discDiffering + " of " + disc + " disc pixels changed, "
                + coronaDiffering + " of " + corona + " corona pixels");
            verify(disc > 100 && corona > 100);
            verify(discDiffering > 0, "the granulation moves with the instant");
            compare(coronaDiffering, 0, "the corona stands still");
        }

        function test_discHidesTheStars_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // The night sky on (always "day" with the Sun): every disc pixel as with the night sky off, and
        // the Milky Way map never requested.
        function test_discHidesTheStars(data) {
            const view = create({ view: "wholeEarth" }, data.size);
            tryVerify(() => view.ready, 30000, "the view did not become ready");
            const off = grabView(view, data.size);
            view.nightSky = true;
            waitSky(view);
            const on = grabView(view, data.size);
            const sky = findChild(view, "nightSky");
            compare(sky.alwaysDay, true);
            compare(sky.skyExposure.dark, 0);
            compare(String(findChild(view, "milkyWayImage").source), "", "the Milky Way map is never requested");
            let disc = 0, differing = 0, around = 0;
            for (let y = 0; y < off.height; ++y) {
                for (let x = 0; x < off.width; ++x) {
                    const r = discAt(off, x, y).r;
                    const d = maxDiff(on.image, off.image, x, y);
                    if (r < 0.99) {
                        disc += 1;
                        if (d > 0)
                            differing += 1;
                    } else if (d > 0) {
                        around += 1;
                    }
                }
            }
            console.log("sun: " + data.tag + " " + disc + " disc pixels, " + differing + " changed by the night sky; "
                + around + " pixels around the disc changed");
            verify(disc > 100);
            compare(differing, 0, "the night sky shows through the disc");
        }

        function test_everyView_data() {
            const rows = [];
            for (const v of ["wholeEarth", "closeUp", "horizon", "sideView", "sideViewMirrored", "farOut"]) {
                for (const o of orientations)
                    rows.push({ tag: v + "-" + o.name, view: v, size: o });
            }
            return rows;
        }

        // Every built-in view renders the Sun, the camera outside the corona (Whole Earth, Far Out) or
        // inside it (Close-up, Horizon, Side View); every sampled pixel beyond 3.2 radii is black.
        function test_everyView(data) {
            const r = render({ view: data.view }, data.size);
            verify(r.view.ready);
            const effect = findChild(r.view, "sunEffect");
            const rect = Camera.globeScreenRect(r.params, r.width, r.height, BodyLook.SUN_EXTENT);
            compare(effect.width, rect.width);
            compare(effect.height, rect.height);
            const distance = Math.sqrt(dot(Camera.cameraBasis(r.params).position, Camera.cameraBasis(r.params).position));
            let lit = 0, beyond = 0;
            for (let y = 0; y < r.height; y += 3) {
                for (let x = 0; x < r.width; x += 3) {
                    if (maxChannel(r.image, x, y) > blackMax)
                        lit += 1;
                    if (discAt(r, x, y).r > 3.25) {
                        beyond += 1;
                        verify(maxChannel(r.image, x, y) <= blackMax, "black beyond 3.2 radii at " + x + "," + y);
                    }
                }
            }
            console.log("sun: " + data.tag + " camera at " + distance.toFixed(2) + " radii, item " + rect.width.toFixed(0) + "x"
                + rect.height.toFixed(0) + ", " + lit + " sampled pixels lit, " + beyond + " beyond 3.2 radii (black)");
            verify(lit > 0, "something of the Sun is drawn");
        }

        // --- Only the Sun's item ----------------------------------------------------------------

        function test_noOtherMaps() {
            const r = render({ view: "wholeEarth", cloudMode: "bundled" }, orientations[0]);
            for (const name of ["dayMapImage", "nightMapImage", "normalSpecularImage", "coarseReliefImage", "cloudMapImageA", "cloudMapImageB",
                    "bodyMapImage", "ringMapImage", "sunImageA", "sunImageB", "viewMoonImage"]) {
                const image = findChild(r.view, name);
                verify(image, name);
                compare(String(image.source), "", name + " holds no source");
                compare(image.status, Image.Null, name + " holds no image");
            }
            verify(!findChild(r.view, "earthEffect").visible);
            verify(!findChild(r.view, "bodyEffect").visible);
            verify(!findChild(r.view, "viewMoon").visible);
            compare(findChild(r.view, "cloudLayer").effectiveMode, "off");
            compare(r.view.shadowGeometry, null, "no eclipse geometry");
            compare(r.view.lunarShadow, null);
        }

        function test_noSunItemWithAnotherBody() {
            const r = create({ body: "mars", view: "wholeEarth", bodyMapBase: fixture("planets/"), sunImage: fixture("sun-disc.png") },
                orientations[0]);
            tryVerify(() => r.ready, 30000, "the view did not become ready");
            verify(!findChild(r, "sunEffect").visible);
            for (const name of ["sunImageA", "sunImageB"])
                compare(String(findChild(r, name).source), "", "the picture of the Sun is held only with the Sun");
            compare(r.sunImageDisc.radius, 0);
        }

        // --- The picture of the disc --------------------------------------------------------------

        function test_imageReplacesTheDisc_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // The picture of the disc replaces the procedural disc in the same item and pass: the centre
        // shows the fixture's green, the corona is the procedural frame's. The disc is found by the limb
        // rule in the 64×64 fixture (a disc of radius 0.4: a span of 80 % of the width).
        function test_imageReplacesTheDisc(data) {
            const procedural = render({ view: "wholeEarth" }, data.size);
            const centre = Camera.projectToScreen({ x: 0, y: 0, z: 0 }, procedural.params, procedural.width, procedural.height);
            const cx = Math.floor(centre.x), cy = Math.floor(centre.y);
            procedural.view.visible = false;

            const pictured = render({ view: "wholeEarth", sunImage: fixture("sun-disc.png") }, data.size);
            const effect = findChild(pictured.view, "sunEffect");
            compare(pictured.view.sunImageDisc.width, 64);
            verify(pictured.view.sunImageDisc.plausible);
            verify(Math.abs(pictured.view.sunImageDisc.radius - 0.4) < 1.5 / 64, "radius " + pictured.view.sunImageDisc.radius);
            compare(effect.hasImage, 1);
            verify(!pictured.view.sunLiveImageShown, "a local picture is not the live image");
            // #20C040 decoded, times upstream's 1.08, encoded.
            const expected = [0x20, 0xC0, 0x40].map(c => Math.round(255 * linearToSrgb(srgbToLinear(c / 255) * 1.08)));
            const got = [pictured.image.red(cx, cy), pictured.image.green(cx, cy), pictured.image.blue(cx, cy)];
            console.log("sun: " + data.tag + " picture centre " + got + ", expected " + expected);
            for (let i = 0; i < 3; ++i)
                verify(Math.abs(got[i] - expected[i]) <= 3, "channel " + i + ": " + got[i] + " vs " + expected[i]);
            verify(got[1] > got[0] + 100 && got[1] > got[2] + 100, "green dominates");
            compare(coronaDiffering(pictured, procedural), 0, "the corona is the procedural frame's");
        }

        // The pixels of the corona (beyond 1.01 radii) that differ between two frames; at least 100 compared.
        function coronaDiffering(a, b) {
            let corona = 0, differing = 0;
            for (let y = 0; y < a.height; ++y) {
                for (let x = 0; x < a.width; ++x) {
                    if (discAt(a, x, y).r > 1.01) {
                        corona += 1;
                        if (maxDiff(a.image, b.image, x, y) > 0)
                            differing += 1;
                    }
                }
            }
            verify(corona > 100, corona + " corona pixels");
            return differing;
        }

        // The pixel nearest the disc point (u, v) (solar radii in the camera's right and up axes).
        function pixelAtDisc(r, u, v) {
            let best = null, bestErr = Infinity;
            for (let y = 0; y < r.height; ++y) {
                for (let x = 0; x < r.width; ++x) {
                    const d = discAt(r, x, y);
                    const err = Math.hypot(d.u - u, d.v - v);
                    if (err < bestErr) {
                        bestErr = err;
                        best = { x: x, y: y };
                    }
                }
            }
            return best;
        }

        function test_sdoImage_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // An SDO-like picture (sdo-disc.png: SDO's disc geometry, the upper half red, the lower half
        // green, blue caption rows directly below the disc): the limb found where the fixture's circle
        // has R + G ≥ 60 on the middle row, the picture north up and not mirrored, no pixel of the disc
        // reading the caption, the corona the procedural frame's. Saved as a reference.
        function test_sdoImage(data) {
            const procedural = render({ view: "wholeEarth" }, data.size);
            procedural.view.visible = false;
            const r = render({ view: "wholeEarth", sunImage: fixture("sdo-disc.png") }, data.size);
            const disc = r.view.sunImageDisc;
            // The fixture's limb on the middle row (y = 512, 0.5 px from the circle's centre row): the
            // circle's extent there (centre 511.5, radius 482.5 px, ImageMagick's pixel coordinates),
            // to the nearest pixel; the disc's pixels are fully red or green, the rest black.
            const half = Math.sqrt(482.5 * 482.5 - 0.5 * 0.5);
            const l = Math.round(511.5 - half), rr = Math.round(511.5 + half);
            console.log("sun: " + data.tag + " limb expected " + l + "–" + rr + ", found centre " + disc.center[0] * 1024 + " radius "
                + disc.radius * 1024 + " px, maxV " + disc.maxV * 1024 + " px");
            verify(disc.plausible);
            compare(disc.width, 1024);
            compare(disc.height, 1024);
            verify(Math.abs(disc.center[0] * 1024 - (l + rr) / 2) <= 1, "the centre");
            verify(Math.abs(disc.radius * 1024 - (rr - l) / 2) <= 1, "the radius");
            verify(disc.maxV * 1024 < 995, "samples stay above the caption rows");
            const effect = findChild(r.view, "sunEffect");
            compare(effect.hasImage, 1);
            compare(effect.imageMaxV, disc.maxV);
            compare(effect.imageShare, 0.5, "the 1024 rows fill the upper half of a 2048-row texture");

            // North up, not mirrored: 0.4 radii above the centre red, below it green.
            const above = pixelAtDisc(r, 0, 0.4), below = pixelAtDisc(r, 0, -0.4);
            verify(r.image.red(above.x, above.y) > r.image.green(above.x, above.y) + 100, "red above the centre");
            verify(r.image.green(below.x, below.y) > r.image.red(below.x, below.y) + 100, "green below the centre");

            // The caption is never sampled: no blue anywhere in the disc.
            let discPixels = 0;
            for (let y = 0; y < r.height; ++y) {
                for (let x = 0; x < r.width; ++x) {
                    if (discAt(r, x, y).r < 1) {
                        discPixels += 1;
                        verify(r.image.blue(x, y) <= blackMax, "no caption blue in the disc at " + x + "," + y + ": " + r.image.blue(x, y));
                    }
                }
            }
            verify(discPixels > 1000, discPixels + " disc pixels");
            compare(coronaDiffering(r, procedural), 0, "the corona is the procedural frame's");
            r.image.save(localPath("../../build/render/sun-image-whole-earth-" + data.tag + ".png"));
        }

        function test_noDiscImage_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        // A picture without a plausible disc (sdo-nodisc.png: a blob spanning 20 % of the width): not
        // shown; the procedural frame pixel for pixel.
        function test_noDiscImage(data) {
            const procedural = render({ view: "wholeEarth" }, data.size);
            procedural.view.visible = false;
            const r = render({ view: "wholeEarth", sunImage: fixture("sdo-nodisc.png") }, data.size);
            verify(!r.view.sunImageDisc.plausible);
            compare(findChild(r.view, "sunEffect").hasImage, 0);
            compare(findChild(r.view, "sunImageA").status, Image.Null);
            compare(findChild(r.view, "sunImageB").status, Image.Null);
            let differing = 0;
            for (let y = 0; y < r.height; ++y) {
                for (let x = 0; x < r.width; ++x) {
                    if (maxDiff(r.image, procedural.image, x, y) > 0)
                        differing += 1;
                }
            }
            compare(differing, 0, "the procedural frame");
        }
    }
}
