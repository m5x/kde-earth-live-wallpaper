// SPDX-License-Identifier: MIT
// Proof that Qt Quick imports the package's sky module and the sky section of the pacing
// module (with the Moon's day term) (the same files the Node tests import, with their imports of astronomy.mjs and
// camera.mjs) and evaluates them to the same answers. The expected values are what the
// modules return under Node for the same inputs.
import QtQuick
import QtTest
import "../../package/contents/ui/sky.mjs" as Sky
import "../../package/contents/ui/pacing.mjs" as Pacing

TestCase {
    name: "Sky"

    function test_siriusDirection() {
        // Sirius (J2000.0 RA 101.287155°, Dec −16.716117°) at 2024-12-21T00:00:00Z.
        const v = Sky.skyDirection(101.287155, -16.716117, 1734739200000);
        verify(Math.abs(v.x - 0.9383499282211814) <= 1e-12, "x: " + v.x);
        verify(Math.abs(v.y - -0.28809030092142046) <= 1e-12, "y: " + v.y);
        verify(Math.abs(v.z - -0.1910586054652058) <= 1e-12, "z: " + v.z);
    }

    function test_exposureAtFallbackPlace() {
        // Prague Castle (50.09° N, 14.40° E) at 2026-03-20T21:00:00Z.
        const e = Sky.exposureAt(50.09, 14.40, 1774040400000);
        verify(Math.abs(e.cd - -0.5400910531629056) <= 1e-12, "cd: " + e.cd);
        verify(Math.abs(e.dark - 1) <= 1e-12, "dark: " + e.dark);
        verify(Math.abs(e.deep - 0.6483277602728257) <= 1e-12, "deep: " + e.deep);
        verify(Math.abs(e.starExposure - 60.2) <= 1e-12, "starExposure: " + e.starExposure);
        verify(Math.abs(e.milkyWayStrength - 0.05510785962319019) <= 1e-12, "milkyWayStrength: " + e.milkyWayStrength);
    }

    function test_precessionCachePerDay() {
        const a = Sky.precessionMatrix(1774040400000); // 2026-03-20T21:00:00Z
        const b = Sky.precessionMatrix(1774044000000); // 22:00 the same UTC day
        const c = Sky.precessionMatrix(1774051200000); // 00:00 the next UTC day
        verify(a === b, "same UTC day, same matrix object");
        verify(c !== a, "the next UTC day, another matrix object");
    }

    function test_redrawIntervalWithSky() {
        // Whole Earth at the fallback place, 3840×2160, fixed, maxFps 30, while dark.
        const camera = { lat: 50.09, lon: 14.40, zoom: 0.62, pitch: 0, heading: 0, tilt: 18, fov: 30, shiftX: 0, shiftY: 0 };
        const ms = Pacing.redrawIntervalWithSkyMs({
            motion: "fixed", speed: 0.4, camera: camera, pixelWidth: 3840, pixelHeight: 2160,
            maxFps: 30, maxIntervalMs: 60000, dark: 1,
        });
        verify(Math.abs(ms - 3225.2836133644646) <= 1e-9, "interval: " + ms);
    }

    function test_redrawIntervalWithTheMoon() {
        // Whole Earth over 0° N 0° E, 3840×2160, fixed, maxFps 30, by day with the Moon in frame
        // (its speed as skybodies.mjs moonImageSpeed gives it at 2026-01-06 14:20 UTC).
        const camera = { lat: 0, lon: 0, zoom: 0.62, pitch: 0, heading: 0, tilt: 18, fov: 30, shiftX: 0, shiftY: 0 };
        const ms = Pacing.redrawIntervalWithSkyMs({
            motion: "fixed", speed: 0.4, camera: camera, pixelWidth: 3840, pixelHeight: 2160,
            maxFps: 30, maxIntervalMs: 60000, dark: 0,
            moon: { nightSky: true, inFrame: true, visible: true, pxPerSec: 0.26323054487521796 },
        });
        verify(Math.abs(ms - 3798.951221538674) <= 1e-9, "interval: " + ms);
    }
}
