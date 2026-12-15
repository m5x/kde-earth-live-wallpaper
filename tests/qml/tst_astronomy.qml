// SPDX-License-Identifier: MIT
// Proof that Qt Quick imports the package's astronomy module (the same file the Node
// tests import) and evaluates it to the same answers.
import QtQuick
import QtTest
import "../../package/contents/ui/astronomy.mjs" as Astronomy

TestCase {
    name: "Astronomy"

    // The Moon and the planets at two instants. Expected values are what the module returns
    // for these instants under Node; Qt Quick must evaluate the same file to the same answers
    // within 1e-9° for angles and matrix entries and 1e-9 relative for distances and vectors.

    // 2024-06-20T20:51:00Z (June solstice)
    readonly property var expectedNow: ({
        ms: 1718916660000,
        moonFromEarth: [-27.072416677516177, 31.230768063360074, 60.358202870335745],
        moonPositionEarthFixed: [45.956488485702, -27.470001264455572, -27.865980160958895],
        // [sun.lat, sun.lon, earth.lat, earth.lon, sunDistance, earthDistance]: geometric, then with the light-time
        bodyState: {
            moon: [[-0.01024312586475746, 9.33854777958303, 4.452600424830394, -5.293854701848832, 1.0187200814546389, 0.002573384802734311],
                [-0.010243143986296608, 9.338728986716626, 4.452484008727813, -5.299295212942907, 1.018720078855116, 0.002573447808638684]],
            mercury: [[0.033970992912023566, -179.91892165226562, 3.64490632875037, 155.45169509862427, 0.3231120755509277, 1.3002417717627093],
                [0.033972560474861246, -179.91599405730588, 3.644699360018518, 155.4874631855872, 0.3230816570407592, 1.3003153628612483]],
            venus: [[-1.7887130013652643, 37.206188073109196, -1.1125812255938843, 30.915883614545603, 0.7191408264718213, 1.7279095663564121],
                [-1.788165270599486, 37.175230323562516, -1.1123392609166782, 30.89441431330548, 0.7191415340602693, 1.7279325604936144]],
            mars: [[-23.7615066838236, -124.58916207539599, -17.144167477978534, -88.1214097339127, 1.3947368962251359, 1.7807470999476627],
                [-23.761821061941006, -120.98750899647119, -17.145250732586632, -84.51680911846961, 1.3947307109995182, 1.7806532751220434]],
            jupiter: [[3.032156241460163, -23.556694841293446, 2.919506866023666, -18.81822584759856, 5.02226191965815, 5.933024591104973],
                [3.032195467295842, 6.270134077948486, 2.9195507535412726, 11.009088618160346, 5.022252904074229, 5.932993530755841]],
            saturn: [[4.654631702038767, 72.26525118077569, 1.9127842221726539, 77.52498618637115, 9.680732607616344, 9.442854465916595],
                [4.655416895944118, 116.48216279324339, 1.9135977345201876, 121.74186647991671, 9.68074804846807, 9.442838987416781]],
            uranus: [[64.53699682088259, -80.44308574791121, 66.14438460585241, -79.14962066815568, 19.577772700511353, 20.404190005375742],
                [64.53573747601787, -139.50317078666794, 66.14318374072863, -138.20978703610606, 19.577792054948194, 20.404195939225957]],
            neptune: [[-20.41193197599229, 140.28442355627973, -19.793140771840392, 142.2515762803263, 29.89326519082328, 29.873952328335108],
                [-20.412278184925245, -126.34973854390924, -19.79349869077678, -124.38257755013241, 29.893268622359805, 29.87393724194813]],
        },
        heliocentricSaturn: 343.17410609271775,
        venusGeocentricJ2000: [-0.12348721965925946, 0.7012436104822266, -1.5743823470951015],
        moonToIcrf: [0.168680579685308, -0.000030162881901056146, 0.9856707671059486, 0.39237124166628284, 0.9173547733323184, -0.06711950951601271, -0.9042077586209311, 0.39807062053687303, 0.1547517699902035],
    })

    // 1850-02-11T06:30:00Z
    readonly property var expectedPast: ({
        ms: -3783259800000,
        moonFromEarth: [-16.3155278362848, 74.87635756309305, 63.20451956438671],
        moonPositionEarthFixed: [15.826165707203815, -17.755844516180105, -58.55829367297433],
        // [sun.lat, sun.lon, earth.lat, earth.lon, sunDistance, earthDistance]: geometric, then with the light-time
        bodyState: {
            moon: [[0.0062402258766481025, -171.1958123302444, -1.1807562534875824, -2.2557791111510492, 0.9847361469292475, 0.002694738119697336],
                [0.006240184655237695, -171.1956225343264, -1.1807926669497182, -2.250089354055382, 0.9847361452857925, 0.002694689421267866]],
            mercury: [[0.02580532263662009, 173.49412757393299, -10.664240467783095, -29.103164702540816, 0.3599873720837155, 0.6490763732885867],
                [0.025812019908659264, 173.49977817851268, -10.664596966418394, -29.07036438837469, 0.3599658281991019, 0.6490547520891685]],
            venus: [[2.536703204405238, -127.64217541042498, 0.795313057984568, -121.09612527570222, 0.7282747272826016, 1.7068356264680529],
                [2.536513489713783, -127.67237173211207, 0.7952427051858658, -121.11733291490191, 0.728274759518413, 1.7068131443094978]],
            mars: [[10.590641864290783, 136.60596351293572, -4.083371351011581, 107.36110012693398, 1.6250510495283534, 0.9126873317960194],
                [10.589753487330933, 138.45337943485882, -4.084833895722509, 109.20730760180817, 1.6250465462978723, 0.9127204143672067]],
            jupiter: [[-1.611345894574662, -122.11070691017, -2.03608960060288, -117.05415164933532, 5.427609603265818, 4.543404357417776],
                [-1.6112526846360704, -99.269499045603, -2.0359861209225163, -94.21331981449582, 5.427605368614284, 4.543383393386876]],
            saturn: [[-7.935324083101041, -160.34669837227932, -6.259168797289297, -164.11490467463247, 9.43615815068525, 10.133331025942265],
                [-7.934460692753077, -112.89641887459123, -6.258356096538871, -116.6644762667485, 9.436175813818538, 10.133372154905288]],
            uranus: [[39.64814030297512, 172.71348990684945, 37.196861625958284, 172.2094844934815, 19.89830206807444, 20.361145904078498],
                [39.64687819952243, 113.7785951669249, 37.195629786302156, 113.27461495537297, 19.898315327090977, 20.361178436517978]],
            neptune: [[-25.925322230365104, -55.12764791294416, -26.00710320281059, -55.54791128531079, 29.97552637375979, 30.941288536780313],
                [-25.925518959220366, 41.57395114952901, -26.0072904839241, 41.153723092141114, 29.97553083790867, 30.941296795275115]],
        },
        heliocentricSaturn: 11.461371875914324,
        venusGeocentricJ2000: [1.2975227756587524, -0.4738138814336365, 1.002608053123547],
        moonToIcrf: [-0.7140556138196171, -0.00006777631987754968, 0.70008897704439, 0.27889450426176754, 0.9171972266360953, 0.28454718930897627, -0.6421389537049382, 0.3984334861145909, -0.6549109262161547],
    })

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

    function angleDiff(a, b) {
        return Math.abs(((a - b) % 360 + 540) % 360 - 180);
    }

    function compareAngle(actual, expected, what) {
        verify(angleDiff(actual, expected) <= 1e-9, what + ": " + actual + " vs " + expected);
    }

    function compareRelative(actual, expected, scale, what) {
        verify(Math.abs(actual - expected) <= 1e-9 * Math.abs(scale), what + ": " + actual + " vs " + expected);
    }

    function compareVector(v, expected, what) {
        const length = Math.hypot(expected[0], expected[1], expected[2]);
        compareRelative(v.x, expected[0], length, what + ".x");
        compareRelative(v.y, expected[1], length, what + ".y");
        compareRelative(v.z, expected[2], length, what + ".z");
    }

    function compareState(state, expected, what) {
        compareAngle(state.sun.lat, expected[0], what + " sun.lat");
        compareAngle(state.sun.lon, expected[1], what + " sun.lon");
        compareAngle(state.earth.lat, expected[2], what + " earth.lat");
        compareAngle(state.earth.lon, expected[3], what + " earth.lon");
        compareRelative(state.sunDistance, expected[4], expected[4], what + " sunDistance");
        compareRelative(state.earthDistance, expected[5], expected[5], what + " earthDistance");
    }

    function checkBodies(expected) {
        const ms = expected.ms;
        const moon = Astronomy.moonFromEarth(ms);
        compareAngle(moon.lat, expected.moonFromEarth[0], "moonFromEarth lat");
        compareAngle(moon.lon, expected.moonFromEarth[1], "moonFromEarth lon");
        compareRelative(moon.distance, expected.moonFromEarth[2], expected.moonFromEarth[2], "moonFromEarth distance");
        compareVector(Astronomy.moonPositionEarthFixed(ms), expected.moonPositionEarthFixed, "moonPositionEarthFixed");
        for (let i = 0; i < Astronomy.BODY_IDS.length; i++) {
            const id = Astronomy.BODY_IDS[i];
            compareState(Astronomy.bodyState(id, ms), expected.bodyState[id][0], id);
            compareState(Astronomy.bodyState(id, ms, { lightTime: true }), expected.bodyState[id][1], id + " with the light-time");
        }
        compareAngle(Astronomy.heliocentricLongitude("saturn", ms), expected.heliocentricSaturn, "heliocentricLongitude saturn");
        compareVector(Astronomy.planetGeocentricJ2000("venus", ms), expected.venusGeocentricJ2000, "planetGeocentricJ2000 venus");
        const m = Astronomy.bodyToIcrf("moon", ms);
        compare(m.length, 9);
        for (let i = 0; i < 9; i++)
            verify(Math.abs(m[i] - expected.moonToIcrf[i]) <= 1e-9, "bodyToIcrf moon [" + i + "]: " + m[i] + " vs " + expected.moonToIcrf[i]);
    }

    function test_bodiesAtFixedInstant() {
        checkBodies(expectedNow);
    }

    function test_bodiesIn1850() {
        checkBodies(expectedPast);
    }

    // The Earth–Sun distance in AU (the info line with the Sun shown) at three instants: the
    // June solstice above and near the 2026 perihelion and aphelion. Expected values are what the
    // module returns under Node.
    function test_earthSunDistance() {
        const cases = [[1718916660000, 1.0162379376065698], [1767459600000, 0.9833042029179815],
            [1783339200000, 1.016700809350364]];
        for (let i = 0; i < cases.length; i++)
            compareRelative(Astronomy.earthSunDistanceAu(cases[i][0]), cases[i][1], cases[i][1], "earthSunDistanceAu " + cases[i][0]);
    }

    function test_bodyConstants() {
        compare(Astronomy.BODY_IDS.length, 8);
        compare(Astronomy.BODY_IDS.join(","), "moon,mercury,venus,mars,jupiter,saturn,uranus,neptune");
        compare(Astronomy.BODY_RADII_KM.moon, 1737.4);
        compare(Astronomy.bodyRotationDegPerDay("mars"), 350.891982443297);
    }
}
