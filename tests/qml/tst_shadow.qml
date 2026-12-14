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
}
