// SPDX-License-Identifier: MIT
// Proof that Qt Quick imports the package's sky bodies module (the same file the Node tests
// import, with its imports of astronomy.mjs, sky.mjs and camera.mjs) and evaluates it to the same
// answers: the Moon's disc, the planets' points, the magnitudes and the Moon's image speed at one
// fixed instant (Whole Earth over 0° N 0° E at 2026-01-06 14:20 UTC, by day, the Moon in frame).
// The expected values are what the module returns under Node for the same inputs.
import QtQuick
import QtTest
import "../../package/contents/ui/skybodies.mjs" as SkyBodies

TestCase {
    name: "SkyBodies"

    readonly property real t: 1767709200000 // 2026-01-06T14:20:00Z
    readonly property var camera: ({ lat: 0, lon: 0, zoom: 0.62, pitch: 0, heading: 0, tilt: 18, fov: 30, shiftX: 0, shiftY: 0 })

    function near(actual, expected, what) {
        verify(Math.abs(actual - expected) <= 1e-9 * Math.max(1, Math.abs(expected)), what + ": " + actual + ", expected " + expected);
    }

    function nearVector(actual, expected, what) {
        near(actual.x, expected.x, what + ".x");
        near(actual.y, expected.y, what + ".y");
        near(actual.z, expected.z, what + ".z");
    }

    function test_skyMoon() {
        const m = SkyBodies.skyMoon({ camera: camera, width: 960, height: 540, devicePixelRatio: 2, timeMs: t,
            sunDirection: { x: 0.6, y: -0.39, z: 0.7 } });
        verify(m.inFrame && m.visible);
        compare(m.rect.x, 257);
        compare(m.rect.y, 110);
        compare(m.rect.width, 14);
        compare(m.rect.height, 13);
        near(m.centre.x, 263.87836115625674, "centre.x");
        near(m.centre.y, 116.54215089656742, "centre.y");
        near(m.radiusPx, 4.2226744181774984, "radiusPx");
        near(m.phaseAngleDeg, 56.421762353838886, "phaseAngleDeg");
        const u = m.uniforms;
        nearVector(u.camPos, { x: 237.1716107950465, y: 0.20837422188672602, z: -26.353606715941954 }, "camPos");
        nearVector(u.camForward, { x: -0.9700635084247973, y: -0.24156186699873072, z: 0.024993079735418477 }, "camForward");
        nearVector(u.camRight, { x: 0.11797086088276187, y: -0.5586858852813863, z: -0.8209463792294439 }, "camRight");
        nearVector(u.camUp, { x: -0.21227262095040306, y: 0.7934216697314497, z: -0.5704580513897628 }, "camUp");
        near(u.planeMap.x, -0.22130618485977913, "planeMap.x");
        near(u.planeMap.y, 0.15878470662585048, "planeMap.y");
        near(u.planeMap.z, 0.013893661829761919, "planeMap.z");
        near(u.planeMap.w, -0.012901257413350352, "planeMap.w");
        near(u.planePerPixel, 0.0004962022082057828, "planePerPixel");
        nearVector(u.sunDir, { x: 0.6416958232349516, y: -0.016353557169064642, z: 0.7667848665764967 }, "sunDir");
        nearVector(u.earthPos, { x: 215.441506008541, y: -5.202781477424112, z: -25.793744153469085 }, "earthPos");
        near(u.earthRadius, 3.6710815010935876, "earthRadius");
    }

    function test_planetPoints() {
        const p = SkyBodies.planetPoints({ camera: camera, width: 960, height: 540, devicePixelRatio: 2, timeMs: t,
            exposure: 2.2, sizeScale: 2 });
        compare(p.length, 7);
        const jupiter = p[3];
        compare(jupiter.name, "jupiter");
        verify(jupiter.drawn && !jupiter.inFrame);
        near(jupiter.x, 1726.9637608777052, "jupiter.x");
        near(jupiter.y, -691.7308610658285, "jupiter.y");
        near(jupiter.image.flux, 61.73238793466353, "jupiter flux");
        near(jupiter.image.radius, 14.382521155971796, "jupiter radius");
        near(p[1].image.flux, 99.19471773719471, "venus flux");
        verify(!p[1].drawn, "Venus is behind the Earth");
        near(p[6].image.flux, 0.0460309350965006, "neptune flux");
    }

    function test_magnitudes() {
        const expected = {
            moon: -11.685821702938041, mercury: -0.7033033794217209, venus: -3.98410101447956, mars: 1.166029971915873,
            jupiter: -2.679515043213838, saturn: 1.0488156839834826, uranus: 5.6363486249537935, neptune: 7.903510364885364
        };
        for (const name of SkyBodies.SKY_BODY_IDS)
            near(SkyBodies.magnitude(name, t), expected[name], name);
    }

    function test_moonImageSpeed() {
        const s = SkyBodies.moonImageSpeed({ camera: camera, timeMs: t, stepMs: 60000, pixelWidth: 3840, pixelHeight: 2160 });
        verify(s.inFrame && s.visible);
        near(s.pxPerSec, 0.26323054487521796, "pxPerSec");
    }
}
