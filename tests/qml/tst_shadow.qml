// SPDX-License-Identifier: MIT
// Proof that Qt Quick imports the package's shadow module (the same file the Node tests
// import, with its imports of astronomy.mjs, sky.mjs and data/moon-series.mjs) and evaluates it to the same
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
        checkVector(g.moon, -3.9780169542529444, 7.751801167518957, 55.734983073967754, "moon");
        checkVector(g.sun, -1591.02674672863, 3103.203021188566, 23229.88471746582, "sun");
        near(g.sunRadius, 0.00464347688780877, "sunRadius");
        near(g.offAxis, 0.34210721779630665, "offAxis");
        near(g.l1, 0.5357386501693904, "l1");
        compare(g.inProgress, true);
        compare(Shadow.solarEclipseInProgress(t), true);
        const u = Shadow.eclipseUniforms(g);
        compare(u.eclipseOn, 1);
        near(u.eclipseCos, 0.9999331683447357, "eclipseCos");
    }

    function test_noEclipse() {
        // 2024-03-20T12:00:00Z, the render tests' default instant.
        const t = 1710936000000;
        const g = Shadow.shadowGeometry(t);
        checkVector(g.moon, -40.047415629659234, 24.525059061755172, -42.103409167749405, "moon");
        checkVector(g.sun, 23348.22950325735, 59.91335511125367, -744.8685636793001, "sun");
        near(g.offAxis, 49.86332192009913, "offAxis");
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
        checkVector(g.moon, -13.322460064061334, 2.9456779008615204, 61.45394772516761, "moon");
        checkVector(g.sun, 4997.160540264659, -978.301599184476, -22755.89965943561, "sun");
        near(g.offAxis, 0.3485444381710335, "offAxis");
        near(g.umbraRadius, 0.7200793070378622, "umbraRadius");
        near(g.penumbraRadius, 1.3091544567386575, "penumbraRadius");
        near(g.moonRadius, 0.2725076, "moonRadius");
        near(g.sunRadiusAtMoon, 0.00466504064324115, "sunRadiusAtMoon");
        compare(g.inProgress, true);
        compare(g.penumbral, true);
        compare(Shadow.lunarEclipseInProgress(t), true);
    }

    function test_noLunarEclipseAtFullMoon() {
        // 2025-04-13T00:22:00Z, a full Moon without an eclipse.
        const t = 1744503720000;
        const g = Shadow.lunarShadowGeometry(t);
        checkVector(g.moon, 62.07610070699233, -12.359836528113366, 6.772516196923675, "moon");
        near(g.offAxis, 2.551510370980498, "offAxis");
        near(g.umbraRadius, 0.7192801124404086, "umbraRadius");
        near(g.penumbraRadius, 1.3099619215843565, "penumbraRadius");
        near(g.sunRadiusAtMoon, 0.004625922420387433, "sunRadiusAtMoon");
        compare(g.inProgress, false);
        compare(g.penumbral, false);
        compare(Shadow.lunarEclipseInProgress(t), false);
    }
}
