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
        checkVector(g.moon, -3.9778904237252717, 7.752237693734483, 55.73527156045492, "moon");
        checkVector(g.sun, -1591.0057321843867, 3103.2115869007794, 23229.885393985245, "sun");
        near(g.sunRadius, 0.004643476813230292, "sunRadius");
        near(g.offAxis, 0.3423940063450343, "offAxis");
        near(g.l1, 0.5357402098932832, "l1");
        compare(g.inProgress, true);
        compare(Shadow.solarEclipseInProgress(t), true);
        const u = Shadow.eclipseUniforms(g);
        compare(u.eclipseOn, 1);
        near(u.eclipseCos, 0.9999331686904455, "eclipseCos");
    }

    function test_noEclipse() {
        // 2024-03-20T12:00:00Z, the render tests' default instant.
        const t = 1710936000000;
        const g = Shadow.shadowGeometry(t);
        checkVector(g.moon, -40.048795978409196, 24.524928534962065, -42.10313263570172, "moon");
        checkVector(g.sun, 23348.22917748838, 59.922366126384745, -744.8893494858715, "sun");
        near(g.offAxis, 49.863094395306916, "offAxis");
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
        checkVector(g.moon, -13.320994376765407, 2.945104758132135, 61.45446783520304, "moon");
        checkVector(g.sun, 4997.137744905392, -978.2914863086936, -22755.905510619225, "sun");
        near(g.offAxis, 0.3487799144150386, "offAxis");
        near(g.umbraRadius, 0.7200785201239143, "umbraRadius");
        near(g.penumbraRadius, 1.3091552567928404, "penumbraRadius");
        near(g.moonRadius, 0.2725076, "moonRadius");
        near(g.sunRadiusAtMoon, 0.004665040529483495, "sunRadiusAtMoon");
        compare(g.inProgress, true);
        compare(g.penumbral, true);
        compare(Shadow.lunarEclipseInProgress(t), true);
    }

    function test_noLunarEclipseAtFullMoon() {
        // 2025-04-13T00:22:00Z, a full Moon without an eclipse.
        const t = 1744503720000;
        const g = Shadow.lunarShadowGeometry(t);
        checkVector(g.moon, 62.07603044752026, -12.36006517238495, 6.772556068179807, "moon");
        near(g.offAxis, 2.5517469738058054, "offAxis");
        near(g.umbraRadius, 0.7192802091047068, "umbraRadius");
        near(g.penumbraRadius, 1.3099618232895767, "penumbraRadius");
        near(g.sunRadiusAtMoon, 0.0046259223433891584, "sunRadiusAtMoon");
        compare(g.inProgress, false);
        compare(g.penumbral, false);
        compare(Shadow.lunarEclipseInProgress(t), false);
    }
}
