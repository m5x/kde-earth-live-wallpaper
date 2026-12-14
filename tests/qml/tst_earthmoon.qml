// SPDX-License-Identifier: MIT
// Proof that Qt Quick imports the package's Earth & Moon module (with its imports of
// astronomy.mjs, sky.mjs and camera.mjs) and evaluates it to the same answers as Node. The
// expected values are what earthmoon.mjs earthMoonParams returns under Node for the same inputs.
import QtQuick
import QtTest
import "../../package/contents/ui/earthmoon.mjs" as EarthMoon

TestCase {
    name: "EarthMoon"

    function compare9(actual, expected, what) {
        const scale = Math.max(Math.abs(expected), 1);
        verify(Math.abs(actual - expected) <= 1e-9 * scale, what + ": " + actual + " (Node " + expected + ")");
    }

    function test_params_data() {
        // 2026-01-29T18:00:00Z, a gibbous Moon.
        return [
            { tag: "landscape 3840×2160", w: 3840, h: 2160, expected: { lat: -27.881725457873095, lon: -141.17896167529085,
                    zoom: 0.2998847456778582, pitch: 1.2137155331477374, heading: -84.4781327191943, tilt: 85.1191359294059,
                    fov: 2.387942593461235, shiftX: 0, shiftY: 0 } },
            { tag: "portrait 2160×3840", w: 2160, h: 3840, expected: { lat: -27.881725457873095, lon: -141.17896167529085,
                    zoom: 0.16868516944379525, pitch: 1.2137155331477374, heading: -84.4781327191943, tilt: 85.1191359294059,
                    fov: 4.2439045135951465, shiftX: 0, shiftY: 0 } }
        ];
    }

    function test_params(data) {
        const p = EarthMoon.earthMoonParams(1769709600000, data.w, data.h);
        for (const key of ["lat", "lon", "zoom", "pitch", "heading", "tilt", "fov", "shiftX", "shiftY"])
            compare9(p[key], data.expected[key], key);
    }
}
