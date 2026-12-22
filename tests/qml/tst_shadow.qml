// SPDX-License-Identifier: MIT
// Proof that Qt Quick imports the package's shadow module (the same file the Node tests
// import, with its imports of astronomy.mjs and sky.mjs) and evaluates it to the same
// answers. The expected values are what the module returns under Node for the same inputs.
import QtQuick
import QtTest
import "../../package/contents/ui/shadow.mjs" as Shadow

TestCase {
    name: "Shadow"

    function near(actual, expected, what) {
        verify(Math.abs(actual - expected) <= 1e-9 * Math.max(1, Math.abs(expected)),
               what + ": " + actual + ", expected " + expected);
    }

    function checkVector(v, x, y, z, what) {
        near(v.x, x, what + ".x");
        near(v.y, y, what + ".y");
        near(v.z, z, what + ".z");
    }

    function test_greatestEclipse2024() {
        // 2024-04-08T18:17:18.3Z, NASA's instant of greatest eclipse.
        const t = 1712600238300;
        const g = Shadow.shadowGeometry(t);
        checkVector(g.moon, -3.97863161726938, 7.751852934744085, 55.735255487255564, "moon");
        checkVector(g.sun, -1591.02674672863, 3103.203021188566, 23229.88471746582, "sun");
        near(g.sunRadius, 0.00464347688780877, "sunRadius");
        near(g.offAxis, 0.34239498195382806, "offAxis");
        near(g.l1, 0.5357401370013495, "l1");
        compare(g.inProgress, true);
        compare(Shadow.solarEclipseInProgress(t), true);
        const u = Shadow.eclipseUniforms(g);
        compare(u.eclipseOn, 1);
        near(u.eclipseCos, 0.9999331686726707, "eclipseCos");
    }

    function test_noEclipse() {
        // 2024-03-20T12:00:00Z, the render tests' default instant.
        const t = 1710936000000;
        const g = Shadow.shadowGeometry(t);
        checkVector(g.moon, -40.04821096725352, 24.525124462104277, -42.10353971733135, "moon");
        checkVector(g.sun, 23348.22950325735, 59.91335511125367, -744.8685636793001, "sun");
        near(g.offAxis, 49.86349073325686, "offAxis");
        compare(g.inProgress, false);
        compare(Shadow.solarEclipseInProgress(t), false);
        compare(Shadow.eclipseUniforms(g).eclipseOn, 0);
        compare(Shadow.eclipseUniforms(null).eclipseOn, 0);
        compare(Shadow.shadowContour(g).length, 0);
    }
    function test_lunarEclipse2025() {
        // 2025-03-14T06:58:41.7Z, NASA's instant of greatest eclipse of the total lunar eclipse.
        const t = 1741935521700;
        const g = Shadow.lunarShadowGeometry(t);
        checkVector(g.moon, -13.32170768347455, 2.9455061809444425, 61.454271278620055, "moon");
        checkVector(g.sun, 4997.160540264659, -978.301599184476, -22755.89965943561, "sun");
        near(g.offAxis, 0.3487788302263264, "offAxis");
        near(g.umbraRadius, 0.7200786178632295, "umbraRadius");
        near(g.penumbraRadius, 1.3091551574306564, "penumbraRadius");
        near(g.moonRadius, 0.2725076, "moonRadius");
        near(g.sunRadiusAtMoon, 0.004665040613850005, "sunRadiusAtMoon");
        compare(g.inProgress, true);
        compare(g.penumbral, true);
        compare(Shadow.lunarEclipseInProgress(t), true);
    }

    function test_noLunarEclipseAtFullMoon() {
        // 2025-04-13T00:22:00Z, a full Moon without an eclipse.
        const t = 1744503720000;
        const g = Shadow.lunarShadowGeometry(t);
        checkVector(g.moon, 62.07601547481783, -12.359695648702736, 6.773310125010991, "moon");
        near(g.offAxis, 2.5516787098996736, "offAxis");
        near(g.umbraRadius, 0.7192802319978365, "umbraRadius");
        near(g.penumbraRadius, 1.309961800023609, "penumbraRadius");
        near(g.sunRadiusAtMoon, 0.004625922426813256, "sunRadiusAtMoon");
        compare(g.inProgress, false);
        compare(g.penumbral, false);
        compare(Shadow.lunarEclipseInProgress(t), false);
    }
}
