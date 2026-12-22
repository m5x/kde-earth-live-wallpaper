// SPDX-License-Identifier: MIT
// Headless render test of the solar eclipse's shadow in the assembled EarthView (build/package)
// at 4K: the total solar eclipse of 2024-04-08 at NASA's instant of greatest eclipse
// (18:17:18.3 UT, tests/node/fixtures/solar-eclipses.json), frames of 3840×2160 and 2160×3840,
// motion "fixed", the clock frozen, clouds and night sky off.
// - Whole Earth over the published greatest-eclipse point, and Close-up with the camera placed
//   as tests/render/tst_earthview.qml closeUpCamera() places it for that point;
// - with the uniform fixture maps (build/render/fixtures/grey.png, night-black.png, flat.png) the
//   view is grabbed with the eclipse, then with the solarEclipse input off on the same view: the
//   umbra is the flat floor of the eclipse/no-eclipse brightness ratio in linear light, and its
//   centroid must lie within the measured bound of the published point projected with camera.mjs.
//   The ratio is taken of the part of the light the eclipse scales: the rim haze, which the
//   shader adds after the eclipse term and which grows towards the horizon, is computed for each
//   pixel as earth.frag computes it and removed from both grabs (blue channel, where the haze is
//   strongest and the grey day map equal to the other channels);
//   every sampled pixel whose ground point lies outside the penumbral cone (plus a margin) must be
//   identical in both grabs;
// - each frame is grabbed once more with the shipped maps, without assertions, for viewing on
//   the 4K screens.
// The grabs go to build/render/eclipse-4k/, which tools/render-test.sh does not compare with
// references. The window needs an X screen of at least 3840×3840 (tools/render-test.sh).
import QtQuick
import QtTest
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/shadow.mjs" as Shadow
import "../../build/package/contents/ui/astronomy.mjs" as Astronomy

Item {
    id: root

    width: 3840
    height: 3840

    TestCase {
        name: "Eclipse"
        when: windowShown

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        // NASA's greatest eclipse of 2024-04-08: 18:17:18.3 UT at 25°17.2′ N, 104°08.3′ W.
        readonly property real geMs: Date.UTC(2024, 3, 8, 18, 17, 18, 300)
        readonly property real geLat: 25 + 17.2 / 60
        readonly property real geLon: -(104 + 8.3 / 60)
        // Bounds of the umbra centroid's distance from the published point: the distances measured
        // on llvmpipe (Whole Earth 0.85 px, Close-up 3.42 px, the same in both orientations)
        // rounded up at 0.1 px. They include the difference between NASA's predicted ΔT and the
        // observed one (1.4 s of the shadow's motion) and the shadow module's own error
        // (docs/development.md "Shadow module"), not only the renderer's placement.
        readonly property var maxPx: ({ wholeEarth: 0.9, closeUp: 3.5 })
        // Ground points farther than this from the penumbral cone (Earth radii, about 64 km) count
        // as outside the penumbra; it covers the WGS 84 lift and the shader's float precision.
        readonly property real penumbraMargin: 0.01
        // Sampling stride of the identity check, pixels.
        readonly property int stride: 4

        function localPath(relative) {
            return decodeURIComponent(Qt.resolvedUrl(relative).toString().replace(/^file:\/\//, ""));
        }

        function fixture(name) {
            return Qt.resolvedUrl("../../build/render/fixtures/" + name).toString();
        }

        // sRGB byte → linear light.
        function lin(v) {
            const c = v / 255;
            return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
        }

        function maxChannel(img, x, y) {
            return Math.max(img.red(x, y), img.green(x, y), img.blue(x, y));
        }

        function smoothstep(e0, e1, x) {
            const t = Math.max(0, Math.min(1, (x - e0) / (e1 - e0)));
            return t * t * (3 - 2 * t);
        }

        // The blue channel of earth.frag rimHaze(N, V, sunN) in linear light: 1.0 · fres · 0.6 ·
        // smoothstep(−0.05, 0.4, sunN), fres = (1 − max(N·V, 0))⁴.
        function rimHazeBlue(N, camPos, sunDir) {
            const v = { x: camPos.x - N.x, y: camPos.y - N.y, z: camPos.z - N.z };
            const vl = Math.hypot(v.x, v.y, v.z);
            const nv = (N.x * v.x + N.y * v.y + N.z * v.z) / vl;
            const sunN = N.x * sunDir.x + N.y * sunDir.y + N.z * sunDir.z;
            return Math.pow(1 - Math.max(nv, 0), 4) * 0.6 * smoothstep(-0.05, 0.4, sunN);
        }

        function camera(view) {
            // tests/render/tst_earthview.qml closeUpCamera(): 22° south and 2° west of the place.
            return view === "closeUp" ? { lat: geLat - 22, lon: geLon - 2 } : { lat: geLat, lon: geLon };
        }

        function create(data, maps) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            frameSpy.target = root.Window.window;
            const place = camera(data.view);
            const view = createTemporaryObject(component, root, {
                width: data.w, height: data.h, view: data.view, lat: place.lat, lon: place.lon,
                motion: "fixed", timeScale: 0, clockStart: geMs, cloudMode: "off", nightSky: false
            });
            verify(view, "EarthView could not be instantiated");
            const names = ["dayMapImage", "nightMapImage", "normalSpecularImage"];
            if (maps)
                for (let i = 0; i < names.length; ++i)
                    findChild(view, names[i]).source = maps[i];
            tryVerify(() => view.ready && names.every(n => findChild(view, n).status === Image.Ready
                && (!maps || findChild(view, n).source.toString() === maps[names.indexOf(n)])), 60000, "the view did not become ready");
            const effect = findChild(view, "earthEffect");
            verify(effect.status !== ShaderEffect.Error, "shader error: " + effect.log);
            return view;
        }

        function draw(view) {
            const effect = findChild(view, "earthEffect");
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

        // The unit-sphere point the shader shades for pixel (x, y): the ray's hit, or the point
        // closest to the ray where it misses (limb pixels).
        function groundPoint(params, frame, basis, x, y) {
            const a = (x + 0.5 - frame.centerX) / frame.focal, b = -(y + 0.5 - frame.centerY) / frame.focal;
            const f = basis.forward, r = basis.right, u = basis.up, p = basis.position;
            let d = { x: f.x + a * r.x + b * u.x, y: f.y + a * r.y + b * u.y, z: f.z + a * r.z + b * u.z };
            const n = Math.hypot(d.x, d.y, d.z);
            d = { x: d.x / n, y: d.y / n, z: d.z / n };
            const tca = -(p.x * d.x + p.y * d.y + p.z * d.z);
            const m2 = p.x * p.x + p.y * p.y + p.z * p.z - tca * tca;
            const t = m2 < 1 ? tca - Math.sqrt(1 - m2) : tca;
            const q = { x: p.x + t * d.x, y: p.y + t * d.y, z: p.z + t * d.z };
            const ql = Math.hypot(q.x, q.y, q.z);
            return { x: q.x / ql, y: q.y / ql, z: q.z / ql };
        }

        function test_umbra_data() {
            const rows = [];
            for (const size of [[3840, 2160], [2160, 3840]])
                for (const view of ["wholeEarth", "closeUp"]) {
                    const orientation = size[0] > size[1] ? "landscape" : "portrait";
                    rows.push({ tag: view + "-" + orientation, view: view, w: size[0], h: size[1] });
                }
            return rows;
        }

        function test_umbra(data) {
            const fixtures = [fixture("grey.png"), fixture("night-black.png"), fixture("flat.png")];
            const view = create(data, fixtures);
            verify(view.eclipseUniforms.eclipseOn === 1, "the eclipse is not in progress at the greatest eclipse");
            const eclipsed = draw(view);
            eclipsed.save(localPath("../../build/render/eclipse-4k/fixture-" + data.tag + ".png"));
            view.solarEclipse = false;
            tryVerify(() => view.eclipseUniforms.eclipseOn === 0, 10000, "the eclipse input did not take effect");
            const plain = draw(view);
            plain.save(localPath("../../build/render/eclipse-4k/fixture-" + data.tag + "-off.png"));

            // The umbra: the floor of the brightness ratio within ±150 px of the published point.
            const params = view.cameraParams;
            const s = Camera.latLonToScreen(geLat, geLon, params, data.w, data.h);
            verify(s.inFront && s.x >= 0 && s.x < data.w && s.y >= 0 && s.y < data.h, "the published point is not in frame: " + JSON.stringify(s));
            const frame = Camera.frameGeometry(params, data.w, data.h), basis = Camera.cameraBasis(params);
            const subsolar = Astronomy.subsolarOfDate(geMs), sunDir = Astronomy.latLonToVec(subsolar.lat, subsolar.lon);
            const ratio = [];
            let floor = 1;
            for (let y = Math.max(0, Math.floor(s.y) - 150); y < Math.min(data.h, Math.floor(s.y) + 150); ++y)
                for (let x = Math.max(0, Math.floor(s.x) - 150); x < Math.min(data.w, Math.floor(s.x) + 150); ++x) {
                    const q = plain.blue(x, y);
                    if (q >= 80) {
                        const haze = rimHazeBlue(groundPoint(params, frame, basis, x, y), basis.position, sunDir);
                        const r = (lin(eclipsed.blue(x, y)) - haze) / (lin(q) - haze);
                        ratio.push([x, y, r]);
                        floor = Math.min(floor, r);
                    }
                }
            let sx = 0, sy = 0, n = 0;
            for (const [x, y, r] of ratio)
                if (r <= floor * 1.15) {
                    sx += x + 0.5;
                    sy += y + 0.5;
                    ++n;
                }
            verify(n > 20, data.tag + ": no umbra found near the published point (" + n + " px)");
            const distance = Math.hypot(sx / n - s.x, sy / n - s.y);
            console.log(data.tag + ": umbra " + n + " px, lowest ratio " + floor.toFixed(4) + ", centroid ("
                + (sx / n).toFixed(1) + ", " + (sy / n).toFixed(1) + "), published point (" + s.x.toFixed(1) + ", "
                + s.y.toFixed(1) + "), distance " + distance.toFixed(2) + " px");
            verify(distance <= maxPx[data.view], data.tag + ": umbra centroid " + distance.toFixed(2) + " px from the published point");

            // Outside the penumbra both grabs are identical.
            const g = Shadow.shadowGeometry(geMs);
            const M = g.moon, S = g.sun;
            let ax = { x: M.x - S.x, y: M.y - S.y, z: M.z - S.z };
            const sm = Math.hypot(ax.x, ax.y, ax.z);
            ax = { x: ax.x / sm, y: ax.y / sm, z: ax.z / sm };
            const tanF1 = Math.tan(Math.asin((Shadow.SUN_RADIUS_KM / Shadow.WGS84_A_KM + Shadow.MOON_RADIUS) / sm));
            let outside = 0, inside = 0, differ = 0;
            for (let y = 0; y < data.h; y += stride)
                for (let x = 0; x < data.w; x += stride) {
                    const P = groundPoint(params, frame, basis, x, y);
                    const w = { x: P.x - M.x, y: P.y - M.y, z: P.z - M.z };
                    const along = w.x * ax.x + w.y * ax.y + w.z * ax.z;
                    const perp = Math.hypot(w.x - along * ax.x, w.y - along * ax.y, w.z - along * ax.z);
                    if (perp <= Shadow.MOON_RADIUS + along * tanF1 + penumbraMargin) {
                        ++inside;
                        continue;
                    }
                    ++outside;
                    if (eclipsed.red(x, y) !== plain.red(x, y) || eclipsed.green(x, y) !== plain.green(x, y)
                        || eclipsed.blue(x, y) !== plain.blue(x, y))
                        ++differ;
                }
            console.log(data.tag + ": " + outside + " sampled pixels outside the penumbra (" + inside + " inside), " + differ + " differ");
            verify(outside > 1000, data.tag + ": pixels outside the penumbra sampled");
            compare(differ, 0, data.tag + ": pixels outside the penumbra differ");

            // The same frame with the shipped maps, for viewing.
            view.destroy();
            wait(0);
            const real = create(data, null);
            draw(real).save(localPath("../../build/render/eclipse-4k/" + data.tag + ".png"));
        }
    }
}
