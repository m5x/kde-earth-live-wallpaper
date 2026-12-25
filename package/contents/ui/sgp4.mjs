// SPDX-License-Identifier: MIT
//
// SGP4 for near-Earth orbits (a period below 225 minutes): where a satellite is at an instant, from
// its published element set. And the reader of CelesTrak's CSV answer for the International Space
// Station.
//
// The code is the project's own, written from the published equations:
// - F. R. Hoots, R. L. Roehrich, "Models for Propagation of NORAD Element Sets", Spacetrack Report
//   No. 3 (1980);
// - D. A. Vallado, P. Crawford, R. Hujsak, T. S. Kelso, "Revisiting Spacetrack Report #3", AIAA
//   2006-6753 (corrections, and the verification cases of the tests).
// There is no deep-space part: initOrbit refuses such an orbit.
//
// Frame and units: states are in TEME (true equator, mean equinox) of date, kilometres and km/s; z is
// the Earth's axis, and turning by the Greenwich mean sidereal time leads to the Earth-fixed frame
// (iss.mjs stationAt). The constants are those of WGS 72, which element sets are made for. Elements
// are { catalog, epochMs, bstar, incl, raan, ecc, argp, ma, n }: the NORAD catalogue number, the
// epoch in Unix ms (UTC, with its fraction), the drag term in 1 / Earth radii, inclination, right
// ascension of the ascending node, argument of perigee and mean anomaly in degrees, eccentricity,
// and the mean motion in revolutions a day.
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "sgp4.mjs" as Sgp4`. It must stay self-contained: no imports, no top-level await, no
// `import.meta`, no object spread. Every function is pure: no clock reads, no state. Time arguments
// are a Date or a finite number of milliseconds since the Unix epoch (UTC); anything else throws
// TypeError. See docs/iss.md and docs/development.md "ISS modules".

// --- Constants ------------------------------------------------------------------------

const TWO_PI = 2 * Math.PI;
const DEG = Math.PI / 180;
const X2O3 = 2 / 3;
const MINUTES_PER_DAY = 1440, MS_PER_MINUTE = 60000;
/** WGS 72: the Earth's radius (km), its gravity (km³/s²) and the zonal harmonics. */
const RE = 6378.135, MU = 398600.8;
const J2 = 0.001082616, J3 = -0.00000253881, J4 = -0.00000165597;
const J3OJ2 = J3 / J2;
/** The square root of the gravity in Earth radii and minutes. */
const XKE = 60 / Math.sqrt(RE * RE * RE / MU);
/** The longest period of the near-Earth model, minutes. */
const MAX_PERIOD_MIN = 225;

// --- Propagation ----------------------------------------------------------------------

/**
 * The orbit constants of an element set, frozen, for propagate and propagateMinutes. Of its fields
 * other modules may read epochMs, ao (the semi-major axis at the epoch, Earth radii of 6378.135 km)
 * and ecco (the eccentricity). Throws RangeError when an element is not a finite number or the orbit
 * is outside the near-Earth model.
 */
export function initOrbit(elements) {
    const e = elements;
    if (e === null || typeof e !== "object")
        throw new RangeError("sgp4: the elements must be an object");
    const values = [e.epochMs, e.incl, e.raan, e.ecc, e.argp, e.ma, e.n, e.bstar];
    for (let i = 0; i < values.length; ++i) {
        if (typeof values[i] !== "number" || !Number.isFinite(values[i]))
            throw new RangeError("sgp4: every element must be a finite number");
    }
    if (!(e.ecc >= 0 && e.ecc < 1) || !(e.n > MINUTES_PER_DAY / MAX_PERIOD_MIN))
        throw new RangeError("sgp4: not a near-Earth orbit");
    const o = {
        epochMs: e.epochMs, ecco: e.ecc, inclo: e.incl * DEG, nodeo: e.raan * DEG,
        argpo: e.argp * DEG, mo: e.ma * DEG, bstar: e.bstar,
    };
    const noKozai = e.n * TWO_PI / MINUTES_PER_DAY;
    const cosio = Math.cos(o.inclo), sinio = Math.sin(o.inclo), cosio2 = cosio * cosio;
    const eccsq = o.ecco * o.ecco, omeosq = 1 - eccsq, rteosq = Math.sqrt(omeosq);

    // The Brouwer mean motion from the Kozai one, which element sets carry.
    const ak = Math.pow(XKE / noKozai, X2O3);
    const d1 = 0.75 * J2 * (3 * cosio2 - 1) / (rteosq * omeosq);
    let del = d1 / (ak * ak);
    const adel = ak * (1 - del * del - del * (1 / 3 + 134 * del * del / 81));
    del = d1 / (adel * adel);
    const no = noKozai / (1 + del);
    const ao = Math.pow(XKE / no, X2O3), po = ao * omeosq, posq = po * po;
    const con42 = 1 - 5 * cosio2, con41 = -con42 - 2 * cosio2;
    const rp = ao * (1 - o.ecco);

    // Atmospheric density constants by perigee height.
    let s4 = 78 / RE + 1, qzms = Math.pow((120 - 78) / RE, 4);
    const perige = (rp - 1) * RE;
    if (perige < 156) {
        const s = perige < 98 ? 20 : perige - 78;
        qzms = Math.pow((120 - s) / RE, 4);
        s4 = s / RE + 1;
    }
    const pinvsq = 1 / posq, tsi = 1 / (ao - s4);
    const eta = ao * o.ecco * tsi, etasq = eta * eta, eeta = o.ecco * eta;
    const psisq = Math.abs(1 - etasq);
    const coef = qzms * Math.pow(tsi, 4), coef1 = coef / Math.pow(psisq, 3.5);
    const cc2 = coef1 * no * (ao * (1 + 1.5 * etasq + eeta * (4 + etasq))
        + 0.375 * J2 * tsi / psisq * con41 * (8 + 3 * etasq * (8 + etasq)));
    const cc1 = o.bstar * cc2;
    const cc3 = o.ecco > 1e-4 ? -2 * coef * tsi * J3OJ2 * no * sinio / o.ecco : 0;
    const x1mth2 = 1 - cosio2;
    const cc4 = 2 * no * coef1 * ao * omeosq * (eta * (2 + 0.5 * etasq) + o.ecco * (0.5 + 2 * etasq)
        - J2 * tsi / (ao * psisq) * (-3 * con41 * (1 - 2 * eeta + etasq * (1.5 - 0.5 * eeta))
            + 0.75 * x1mth2 * (2 * etasq - eeta * (1 + etasq)) * Math.cos(2 * o.argpo)));
    const cc5 = 2 * coef1 * ao * omeosq * (1 + 2.75 * (etasq + eeta) + eeta * etasq);
    const cosio4 = cosio2 * cosio2;
    const temp1 = 1.5 * J2 * pinvsq * no, temp2 = 0.5 * temp1 * J2 * pinvsq, temp3 = -0.46875 * J4 * pinvsq * pinvsq * no;
    const mdot = no + 0.5 * temp1 * rteosq * con41 + 0.0625 * temp2 * rteosq * (13 - 78 * cosio2 + 137 * cosio4);
    const argpdot = -0.5 * temp1 * con42 + 0.0625 * temp2 * (7 - 114 * cosio2 + 395 * cosio4)
        + temp3 * (3 - 36 * cosio2 + 49 * cosio4);
    const xhdot1 = -temp1 * cosio;
    const nodedot = xhdot1 + (0.5 * temp2 * (4 - 19 * cosio2) + 2 * temp3 * (3 - 7 * cosio2)) * cosio;

    Object.assign(o, {
        no: no, ao: ao, con41: con41, x1mth2: x1mth2, x7thm1: 7 * cosio2 - 1, eta: eta,
        cc1: cc1, cc4: cc4, cc5: cc5, mdot: mdot, argpdot: argpdot, nodedot: nodedot, cosio: cosio, sinio: sinio,
        omgcof: o.bstar * cc3 * Math.cos(o.argpo),
        xmcof: o.ecco > 1e-4 ? -X2O3 * coef * o.bstar / eeta : 0,
        nodecf: 3.5 * omeosq * xhdot1 * cc1,
        t2cof: 1.5 * cc1,
        xlcof: -0.25 * J3OJ2 * sinio * (3 + 5 * cosio) / (Math.abs(cosio + 1) > 1.5e-12 ? 1 + cosio : 1.5e-12),
        aycof: -0.5 * J3OJ2 * sinio,
        delmo: Math.pow(1 + eta * Math.cos(o.mo), 3),
        sinmao: Math.sin(o.mo),
        // Below a perigee of 220 km the drag series is cut short.
        simple: rp < 220 / RE + 1,
    });
    if (!o.simple) {
        const cc1sq = cc1 * cc1;
        o.d2 = 4 * ao * tsi * cc1sq;
        const temp = o.d2 * tsi * cc1 / 3;
        o.d3 = (17 * ao + s4) * temp;
        o.d4 = 0.5 * temp * ao * tsi * (221 * ao + 31 * s4) * cc1;
        o.t3cof = o.d2 + 2 * cc1sq;
        o.t4cof = 0.25 * (3 * o.d3 + cc1 * (12 * o.d2 + 10 * cc1sq));
        o.t5cof = 0.2 * (3 * o.d4 + 12 * cc1 * o.d3 + 6 * o.d2 * o.d2 + 15 * cc1sq * (2 * o.d2 + cc1sq));
    }
    return Object.freeze(o);
}

/**
 * The state at an instant given in minutes after the epoch (negative before it):
 * { x, y, z, vx, vy, vz } in TEME (km, km/s), or null when the model gives none: the satellite has
 * decayed, or its eccentricity has left the model's range. Throws TypeError for a non-finite number.
 */
export function propagateMinutes(orbit, minutes) {
    if (typeof minutes !== "number" || !Number.isFinite(minutes))
        throw new TypeError("sgp4: minutes must be a finite number");
    const o = orbit, t = minutes, t2 = t * t;
    const xmdf = o.mo + o.mdot * t, argpdf = o.argpo + o.argpdot * t, nodedf = o.nodeo + o.nodedot * t;
    let argpm = argpdf, mm = xmdf, nodem = nodedf + o.nodecf * t2;
    let tempa = 1 - o.cc1 * t, tempe = o.bstar * o.cc4 * t, templ = o.t2cof * t2;
    if (!o.simple) {
        const delomg = o.omgcof * t;
        const delm = o.xmcof * (Math.pow(1 + o.eta * Math.cos(xmdf), 3) - o.delmo);
        const temp = delomg + delm;
        mm = xmdf + temp;
        argpm = argpdf - temp;
        const t3 = t2 * t, t4 = t3 * t;
        tempa = tempa - o.d2 * t2 - o.d3 * t3 - o.d4 * t4;
        tempe = tempe + o.bstar * o.cc5 * (Math.sin(mm) - o.sinmao);
        templ = templ + o.t3cof * t3 + t4 * (o.t4cof + t * o.t5cof);
    }
    const am = o.ao * tempa * tempa;
    let em = o.ecco - tempe;
    // tempa falls through 0 long after the decay; its square alone would bring the orbit back.
    if (!(tempa > 0 && am >= 0.95 && em >= -0.001 && em < 1))
        return null;
    const nm = XKE / Math.pow(am, 1.5);
    if (em < 1e-6)
        em = 1e-6;
    mm = mm + o.no * templ;
    const xlm = mm + argpm + nodem;
    nodem = nodem % TWO_PI;
    argpm = argpm % TWO_PI;
    mm = (xlm % TWO_PI - argpm - nodem) % TWO_PI;

    // Long-period terms and Kepler's equation.
    const axnl = em * Math.cos(argpm);
    const templp = 1 / (am * (1 - em * em));
    const aynl = em * Math.sin(argpm) + templp * o.aycof;
    const xl = mm + argpm + nodem + templp * o.xlcof * axnl;
    const u = (xl - nodem) % TWO_PI;
    let eo1 = u, tem5 = 1, sineo1 = 0, coseo1 = 0;
    for (let k = 0; k < 10 && Math.abs(tem5) >= 1e-12; ++k) {
        sineo1 = Math.sin(eo1);
        coseo1 = Math.cos(eo1);
        tem5 = (u - aynl * coseo1 + axnl * sineo1 - eo1) / (1 - coseo1 * axnl - sineo1 * aynl);
        tem5 = Math.max(-0.95, Math.min(0.95, tem5));
        eo1 += tem5;
    }
    const ecose = axnl * coseo1 + aynl * sineo1, esine = axnl * sineo1 - aynl * coseo1;
    const el2 = axnl * axnl + aynl * aynl, pl = am * (1 - el2);
    if (!(pl >= 0))
        return null;
    const rl = am * (1 - ecose), rdotl = Math.sqrt(am) * esine / rl, rvdotl = Math.sqrt(pl) / rl;
    const betal = Math.sqrt(1 - el2), tesine = esine / (1 + betal);
    const sinu = am / rl * (sineo1 - aynl - axnl * tesine), cosu = am / rl * (coseo1 - axnl + aynl * tesine);
    const sin2u = (cosu + cosu) * sinu, cos2u = 1 - 2 * sinu * sinu;
    const tp = 1 / pl, t1 = 0.5 * J2 * tp, tt2 = t1 * tp;
    // Short-period terms.
    const mrt = rl * (1 - 1.5 * tt2 * betal * o.con41) + 0.5 * t1 * o.x1mth2 * cos2u;
    const su = Math.atan2(sinu, cosu) - 0.25 * tt2 * o.x7thm1 * sin2u;
    const xnode = nodem + 1.5 * tt2 * o.cosio * sin2u;
    const xinc = o.inclo + 1.5 * tt2 * o.cosio * o.sinio * cos2u;
    const mvt = rdotl - nm * t1 * o.x1mth2 * sin2u / XKE;
    const rvdot = rvdotl + nm * t1 * (o.x1mth2 * cos2u + 1.5 * o.con41) / XKE;
    if (!(mrt >= 1))
        return null;
    const ss = Math.sin(su), cs = Math.cos(su), sn = Math.sin(xnode), cn = Math.cos(xnode);
    const si = Math.sin(xinc), ci = Math.cos(xinc);
    const xmx = -sn * ci, xmy = cn * ci;
    const ux = xmx * ss + cn * cs, uy = xmy * ss + sn * cs, uz = si * ss;
    const r = mrt * RE, k = RE * XKE / 60;
    return {
        x: r * ux, y: r * uy, z: r * uz,
        vx: (mvt * ux + rvdot * (xmx * cs - cn * ss)) * k,
        vy: (mvt * uy + rvdot * (xmy * cs - sn * ss)) * k,
        vz: (mvt * uz + rvdot * si * cs) * k,
    };
}

/**
 * The state at an instant (a Date or Unix ms), as propagateMinutes gives it. The minutes since the
 * epoch are rounded to about 1e-4 ms by the size of the Unix time, 1 mm of the station's way.
 */
export function propagate(orbit, time) {
    const ms = time instanceof Date ? time.getTime() : time;
    if (typeof ms !== "number" || !Number.isFinite(ms))
        throw new TypeError("sgp4: time must be a Date or a finite number of milliseconds since the Unix epoch");
    return propagateMinutes(orbit, (ms - orbit.epochMs) / MS_PER_MINUTE);
}

// --- CelesTrak's CSV answer -------------------------------------------------------------

/** The station's NORAD catalogue number. */
const CATALOG_NUMBER = 25544;
/** What the station's orbit can be; outside these limits an answer is not its orbit. */
const MIN_MEAN_MOTION = 15, MAX_MEAN_MOTION = 16.5;
const MIN_INCLINATION = 51, MAX_INCLINATION = 52.5;
const MAX_ECCENTRICITY = 0.02;

/**
 * The Unix ms of an epoch "YYYY-MM-DDThh:mm:ss.ffffff" (UTC, an optional Z at the end), with its
 * fraction kept; NaN for anything else, an impossible date or time included.
 */
export function parseEpoch(text) {
    const m = /^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)(\.\d+)?Z?$/.exec(text);
    if (m === null)
        return NaN;
    const ms = Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3]), Number(m[4]), Number(m[5]), Number(m[6]));
    // Date.UTC carries month 13, 30 February or hour 25 over into the next unit.
    if (new Date(ms).toISOString().slice(0, 19) !== m[0].slice(0, 19))
        return NaN;
    return ms + (m[7] === undefined ? 0 : Number("0" + m[7]) * 1000);
}

/** The value of a plain decimal number; NaN for anything else, an empty field included. */
function decimal(field) {
    return /^[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?$/.test(field) ? Number(field) : NaN;
}

/** The fields of an element set. */
const ELEMENT_FIELDS = ["catalog", "epochMs", "bstar", "incl", "raan", "ecc", "argp", "ma", "n"];

/**
 * The object e itself when it is an element set of the station, else null: catalogue number 25544,
 * every field a finite number, mean motion between 15 and 16.5 revolutions a day, inclination between
 * 51° and 52.5° (the limits themselves excluded), eccentricity from 0 to below 0.02. Never throws.
 */
export function checkedElements(e) {
    if (typeof e !== "object" || e === null || e.catalog !== CATALOG_NUMBER)
        return null;
    if (!ELEMENT_FIELDS.every((key) => Number.isFinite(e[key])))
        return null;
    const plausible = e.n > MIN_MEAN_MOTION && e.n < MAX_MEAN_MOTION
        && e.incl > MIN_INCLINATION && e.incl < MAX_INCLINATION && e.ecc >= 0 && e.ecc < MAX_ECCENTRICITY;
    return plausible ? e : null;
}

/**
 * The station's elements from CelesTrak's CSV answer (a header of OMM keywords and a row a
 * satellite), or null. The first row of catalogue number 25544 counts; it is refused when it has not
 * as many fields as the header, a value is missing or not a finite number, the epoch is unreadable,
 * or the orbit is not one of the station (checkedElements). Never throws.
 */
export function parseCsv(text) {
    if (typeof text !== "string")
        return null;
    const rows = text.split(/\r?\n/).filter((line) => line.length > 0).map((line) => line.split(","));
    if (rows.length === 0)
        return null;
    const header = rows[0], column = (key) => header.indexOf(key);
    const row = rows.slice(1).find((r) => decimal(r[column("NORAD_CAT_ID")]) === CATALOG_NUMBER);
    if (row === undefined || row.length !== header.length)
        return null;
    const value = (key) => decimal(row[column(key)]);
    const e = {
        catalog: CATALOG_NUMBER, epochMs: parseEpoch(row[column("EPOCH")]), bstar: value("BSTAR"),
        incl: value("INCLINATION"), raan: value("RA_OF_ASC_NODE"), ecc: value("ECCENTRICITY"),
        argp: value("ARG_OF_PERICENTER"), ma: value("MEAN_ANOMALY"), n: value("MEAN_MOTION"),
    };
    return checkedElements(e);
}
