// SPDX-License-Identifier: MIT
// Proof that Qt Quick imports the package's astronomy module (the same file the Node
// tests import) and evaluates it to the same answers.
import QtQuick
import QtTest
import "../../package/contents/ui/astronomy.mjs" as Astronomy

TestCase {
    name: "Astronomy"

    function test_gmstAtJ2000() {
        // Astronomical Almanac: GMST at J2000.0 is 18h 41m 50.5s = 280.46°.
        const gmst = Astronomy.gmstDegOfDate(new Date(Date.UTC(2000, 0, 1, 12, 0, 0)));
        verify(Math.abs(gmst - 280.46) <= 0.01, "GMST at J2000.0: " + gmst);
    }

    function test_subsolarAtFixedInstant() {
        // 2024-06-20T20:51:00Z (June solstice) as epoch milliseconds; expected values are
        // what the module returns for this instant under Node.
        const subsolar = Astronomy.subsolarOfDate(1718916660000);
        verify(Math.abs(subsolar.lat - 23.43578254672871) <= 1e-6, "latitude: " + subsolar.lat);
        verify(Math.abs(subsolar.lon - -132.30418370678967) <= 1e-6, "longitude: " + subsolar.lon);
    }
}
