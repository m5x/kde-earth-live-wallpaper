// SPDX-License-Identifier: MIT
// Checks of the Moon and the Sun of package/contents/ui/shadow.mjs (shadowMoonCentre,
// shadowSunCentre) against JPL Horizons: direction and distance of the Moon and direction of the Sun
// at every central-line row, greatest eclipse and penumbral contact of three solar eclipses, at the
// contacts and greatest eclipses of three lunar eclipses and at 26 instants over 2000 to 2050.
//
// Reference data: tests/node/fixtures/shadow-horizons.json (tools/shadow-horizons-reference.mjs):
// apparent geocentric vectors in the ICRF equator and the Moon's geometric distance at instants of
// Terrestrial Time. The vectors are turned to the module's frame as the module turns its own: precessed to the mean equator of date (sky.mjs
// precessionMatrixOfCenturies), then by −GMST about the pole, at the UT the module's ΔT gives for the
// TT. Both sides use the same ΔT, so the comparison measures the positions alone.
//
// Bounds: each is the measured worst case of this file's report lines rounded up (0.1″, 0.1 km). The
// module and the fixture are deterministic, so a bound fails only when one of them changes
// (docs/development.md "Shadow module").
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

import * as shadow from "../../package/contents/ui/shadow.mjs";
import { gmstDegOfDate } from "../../package/contents/ui/astronomy.mjs";
import { precessionMatrixOfCenturies } from "../../package/contents/ui/sky.mjs";

const INSTANTS = JSON.parse(readFileSync(new URL("fixtures/shadow-horizons.json", import.meta.url), "utf8")).instants;
const DEG = Math.PI / 180;
const ARCSEC = DEG / 3600;
const J2000_MS = Date.UTC(2000, 0, 1, 12);
const MS_PER_CENTURY = 36525 * 86400000;

// Largest separation from Horizons (arcseconds) and largest difference in distance (km) per group.
const BOUNDS = {
    solar: { moonArcsec: 0.5, moonKm: 0.3, sunArcsec: 1.7 },
    lunar: { moonArcsec: 0.2, moonKm: 0.3, sunArcsec: 0.7 },
    general: { moonArcsec: 0.3, moonKm: 0.5, sunArcsec: 1.4 },
};

/** The UT instant (ms) whose TT by the module's ΔT is tt (ms). */
function utOf(tt) {
    let ut = tt;
    for (let i = 0; i < 4; i++)
        ut = tt - shadow.deltaTSeconds(ut) * 1000;
    return ut;
}

/** A Horizons vector (ICRF equator, km) in the module's Earth-fixed frame, km, at the UT and TT instants. */
function earthFixed(v, ut, tt) {
    const p = precessionMatrixOfCenturies((tt - J2000_MS) / MS_PER_CENTURY);
    // Standard axes (x, y, z) → the sky-vector layout (x, z, −y).
    const s = [v[0], v[2], -v[1]];
    const d = [0, 3, 6].map((row) => p[row] * s[0] + p[row + 1] * s[1] + p[row + 2] * s[2]);
    const g = gmstDegOfDate(ut) * DEG, c = Math.cos(g), n = Math.sin(g);
    return { x: c * d[0] - n * d[2], y: d[1], z: n * d[0] + c * d[2] };
}

const length = (a) => Math.hypot(a.x, a.y, a.z);
function separation(a, b) {
    const cross = { x: a.y * b.z - a.z * b.y, y: a.z * b.x - a.x * b.z, z: a.x * b.y - a.y * b.x };
    return Math.atan2(length(cross), a.x * b.x + a.y * b.y + a.z * b.z) / ARCSEC;
}
const signed = (x, digits) => (x >= 0 ? "+" : "−") + Math.abs(x).toFixed(digits);
/** Right ascension and declination differences a − b in arcseconds of arc, as text. */
function difference(a, b) {
    const lon = (v) => Math.atan2(-v.z, v.x), lat = (v) => Math.asin(v.y / length(v));
    const text = (x) => signed(x, 2) + "″";
    const d = Math.atan2(Math.sin(lon(a) - lon(b)), Math.cos(lon(a) - lon(b)));
    return `RA ${text(d * Math.cos(lat(b)) / ARCSEC)}, Dec ${text((lat(a) - lat(b)) / ARCSEC)}`;
}

for (const group of Object.keys(BOUNDS)) {
    test(`the shadow's Moon and Sun lie on JPL Horizons' at the ${group} instants`, () => {
        const worst = { moonArcsec: 0, moonKm: 0, sunArcsec: 0 };
        let count = 0;
        for (const name of Object.keys(INSTANTS).filter((key) => key.split(" ")[0] === group)) {
            for (const instant of INSTANTS[name]) {
                const tt = Date.parse(instant.tt), ut = utOf(tt);
                const moon = shadow.shadowMoonCentre(ut), sun = shadow.shadowSunCentre(ut);
                const moonRef = earthFixed(instant.moon, ut, tt), sunRef = earthFixed(instant.sun, ut, tt);
                const km = length(moon) * shadow.WGS84_A_KM - instant.moonDistance;
                worst.moonArcsec = Math.max(worst.moonArcsec, separation(moon, moonRef));
                worst.moonKm = Math.max(worst.moonKm, Math.abs(km));
                worst.sunArcsec = Math.max(worst.sunArcsec, separation(sun, sunRef));
                count++;
                if (instant.label === "greatest")
                    console.log(`# ${name} greatest eclipse, module − Horizons: Moon ${difference(moon, moonRef)}, distance ${signed(km, 1)} km; Sun ${difference(sun, sunRef)}`);
            }
        }
        console.log(`# ${group}, ${count} instants: Moon within ${worst.moonArcsec.toFixed(3)}″ and ${worst.moonKm.toFixed(2)} km, Sun within ${worst.sunArcsec.toFixed(3)}″`);
        assert.ok(count > 0);
        for (const key of Object.keys(worst))
            assert.ok(worst[key] <= BOUNDS[group][key], `${key}: ${worst[key]} > ${BOUNDS[group][key]}`);
    });
}
