// SPDX-License-Identifier: MIT
// Pure derivation of the constellation figures, constellation names and deep-sky objects from
// d3-celestial (BSD 3-Clause, Olaf Frohn): a port of Earth Now's design/stars/labels.py (its
// selection, object kinds, English common names, rounding and checks), and the encoding of
// the results as the shipped files:
//   package/contents/textures/sky-lines.png  figure segments, 4 RGB texels each
//   package/contents/data/sky-labels.mjs     names and objects (NAMES, DSO)
//   package/contents/ui/SkyNames.qml         every name as a literal tr.i18nc(...) message
// No I/O; tools/sky/build.mjs reads the d3-celestial files and writes the outputs. The
// positions are d3-celestial's J2000.0 values (rounded as labels.py rounds them); they are not
// moved by proper motion. See docs/development.md "Night-sky data".
//
// Segment record = 4 RGB texels, 1024 segments per row (DATA_TABLE_WIDTH texels, stars.mjs), rows
// padded with zero:
// RA and Dec of the first end, then of the second end, 24 bits each as in the star table.
import { DATA_TABLE_WIDTH, encodeDec, encodeRa, put24 } from "./stars.mjs";

export const LINE_TEXELS_PER_SEGMENT = 4;
export const LINE_SEGMENTS_PER_ROW = Math.floor(DATA_TABLE_WIDTH / LINE_TEXELS_PER_SEGMENT);
export const CONSTELLATION_COUNT = 89;
export const TRANSLATION_DOMAIN = "plasma_wallpaper_io.github.m5x.earthlive";
export const CONSTELLATION_CONTEXT = "@label:sky constellation name (Latin)";
export const OBJECT_CONTEXT = "@label:sky common name of a deep-sky object";

/** d3-celestial object type → label kind (labels.py KIND). */
export const KIND = {
    oc: "oc", gc: "gc", s: "gal", e: "gal", i: "gal", sd: "gal", sfr: "neb", en: "neb", rn: "neb", snr: "neb",
    pn: "neb", pos: "pos",
};
/** English common names by designation (labels.py NAMES, its English column). */
export const COMMON_NAMES = {
    M1: "Crab Nebula", M6: "Butterfly Cluster", M7: "Ptolemy Cluster", M8: "Lagoon Nebula", M11: "Wild Duck Cluster",
    M13: "Hercules Cluster", M16: "Eagle Nebula", M17: "Omega Nebula", M20: "Trifid Nebula",
    M24: "Small Sagittarius Star Cloud", M27: "Dumbbell Nebula", M31: "Andromeda Galaxy", M33: "Triangulum Galaxy",
    M42: "Orion Nebula", M44: "Beehive Cluster", M45: "Pleiades", M51: "Whirlpool Galaxy", M57: "Ring Nebula",
    M63: "Sunflower Galaxy", M64: "Black Eye Galaxy", M76: "Little Dumbbell Nebula", M77: "Cetus A",
    M81: "Bode's Galaxy", M82: "Cigar Galaxy", M83: "Southern Pinwheel Galaxy", M87: "Virgo A", M97: "Owl Nebula",
    M101: "Pinwheel Galaxy", M102: "Spindle Galaxy", M104: "Sombrero Galaxy", LMC: "Large Magellanic Cloud",
    SMC: "Small Magellanic Cloud", "47 Tuc": "47 Tucanae", "ω Cen": "Omega Centauri", "η Car": "Carina Nebula",
    "h Per": "Double Cluster", "χ Per": "", "Mel 25": "Hyades", "Mel 20": "Alpha Persei Cluster",
    "Mel 111": "Coma Star Cluster", "Cr 399": "Coathanger", "IC 2602": "Southern Pleiades",
    "NGC 2264": "Christmas Tree Cluster", GalCtr: "Galactic Centre",
};
/** Objects of dsos.bright.json whose designation is not shown: their name is their label (labels.py OWN). */
export const OWN = new Set(["LMC", "SMC", "47 Tuc", "ω Cen", "η Car", "h Per", "χ Per", "Mel 25", "Mel 20", "Mel 111",
    "Cr 399", "GalCtr"]);
/** Messier objects labels.py leaves out (a double star and an asterism). */
export const EXCLUDED_MESSIER = new Set(["M40", "M73"]);

/**
 * Python's round(x, 3): the exact decimal value of the double rounded to 3 decimals, with an
 * exact tie (a double whose expansion ends in ...5 at the fourth decimal) rounded to even.
 */
export function round3(x) {
    const digits = Math.abs(x).toFixed(60).split(".")[1];
    if (digits[3] === "5" && /^0*$/.test(digits.slice(4))) {
        const f = Math.floor(Math.abs(x) * 1000), even = f % 2 === 0 ? f : f + 1;
        return Math.sign(x) * even / 1000;
    }
    return Number(x.toFixed(3));
}

/** Python's round(x % 360, 3): an RA in degrees wrapped into [0, 360) and rounded. */
export function r3(x) {
    let m = x % 360;
    if (m < 0)
        m += 360;
    return round3(m);
}

function vec(ra, dec) {
    const a = ra * Math.PI / 180, d = dec * Math.PI / 180;
    return [Math.cos(d) * Math.cos(a), Math.cos(d) * Math.sin(a), Math.sin(d)];
}

function sep(a, b) {
    return Math.acos(Math.max(-1, Math.min(1, a[0] * b[0] + a[1] * b[1] + a[2] * b[2]))) * 180 / Math.PI;
}

/**
 * Segments, names and objects from the d3-celestial GeoJSON feature lists and the J2000.0
 * catalogue stars ({ ra, dec } in degrees, used to check that every figure corner is a star):
 *   segments [ra1, dec1, ra2, dec2] per figure edge, in file order;
 *   names    { type: "name", key, ra, dec, rank, text } per constellation, in file order;
 *            Serpens' two parts share an id, so the second key gets a "2";
 *   dso      { type: "dso", kind, ra, dec, mag, desig, name, src? }: the Messier objects (minus
 *            M40, M73), then the bright objects that are not Messier objects (src = their
 *            designation), sorted by magnitude (stable). desig is "" for an object labelled
 *            by its name only, name is "" for an object without a common name.
 * Throws when a figure corner is more than 0.1° from every star, when the constellation count
 * is not 89, or when a bright object listed as Messier lies more than 0.5° from it (except M 4,
 * as labels.py allows).
 */
export function labels({ lines, constellations, messier, dsos, stars }) {
    const starVecs = stars.map((s) => vec(s.ra, s.dec));
    const segments = [], corners = new Map();
    for (const feature of lines) {
        for (const line of feature.geometry.coordinates) {
            for (const c of line)
                corners.set(c.join(","), c);
            for (let i = 0; i + 1 < line.length; i++)
                segments.push([r3(line[i][0]), round3(line[i][1]), r3(line[i + 1][0]), round3(line[i + 1][1])]);
        }
    }
    const cosLimit = Math.cos(0.1 * Math.PI / 180);
    for (const c of corners.values()) {
        const v = vec(c[0], c[1]);
        let best = -1;
        for (const s of starVecs)
            best = Math.max(best, s[0] * v[0] + s[1] * v[1] + s[2] * v[2]);
        if (!(best > cosLimit))
            throw new Error(`no catalogue star within 0.1° of the figure corner ${c}`);
    }
    const names = constellations.map((f) => ({
        type: "name",
        key: f.id,
        ra: r3(f.geometry.coordinates[0]),
        dec: round3(f.geometry.coordinates[1]),
        rank: Number(f.properties.rank),
        text: f.properties.name.replace(/\u00a0/g, " ").trim(),
    }));
    if (names.length !== CONSTELLATION_COUNT)
        throw new Error(`${names.length} constellation names, expected ${CONSTELLATION_COUNT}`);
    const seen = new Map();
    for (const n of names) {
        const count = seen.get(n.key) || 0;
        seen.set(n.key, count + 1);
        if (count)
            n.key += String(count + 1);
    }
    const messierById = new Map(messier.map((f) => [f.id, f]));
    const dso = [];
    for (const [id, f] of messierById) {
        if (EXCLUDED_MESSIER.has(id))
            continue;
        dso.push({
            type: "dso", kind: KIND[f.properties.type], ra: r3(f.geometry.coordinates[0]),
            dec: round3(f.geometry.coordinates[1]), mag: Number(f.properties.mag), desig: id, name: COMMON_NAMES[id] || "",
        });
    }
    for (const f of dsos) {
        const d = f.properties.desig;
        if (d.startsWith("M ")) {
            const m = messierById.get("M" + d.slice(2));
            if (!m)
                throw new Error(`bright object ${d} is not in messier.json`);
            const off = sep(vec(...m.geometry.coordinates), vec(...f.geometry.coordinates));
            if (!(off < 0.5 || d === "M 4"))
                throw new Error(`bright object ${d} is ${off}° from its Messier position`);
            continue;
        }
        dso.push({
            type: "dso", kind: KIND[f.properties.type], ra: r3(f.geometry.coordinates[0]),
            dec: round3(f.geometry.coordinates[1]), mag: Number(f.properties.mag), desig: OWN.has(d) ? "" : d,
            name: COMMON_NAMES[d] || "", src: d,
        });
    }
    for (const d of dso) {
        if (d.kind === undefined)
            throw new Error(`object ${d.desig || d.src} has an unknown type`);
    }
    dso.sort((a, b) => a.mag - b.mag);
    return { segments, names, dso };
}

/** The segment table: { w, h, px, count } with px the w·h·3 RGB bytes, w = DATA_TABLE_WIDTH. */
export function linesImage(segments) {
    const perRow = LINE_SEGMENTS_PER_ROW, w = DATA_TABLE_WIDTH;
    const h = Math.ceil(segments.length / perRow), px = new Uint8Array(w * h * 3);
    segments.forEach((s, i) => {
        const o = (Math.floor(i / perRow) * w + (i % perRow) * LINE_TEXELS_PER_SEGMENT) * 3;
        put24(px, o, encodeRa(s[0]));
        put24(px, o + 3, encodeDec(s[1]));
        put24(px, o + 6, encodeRa(s[2]));
        put24(px, o + 9, encodeDec(s[3]));
    });
    return { w, h, px, count: segments.length };
}

/** The text of package/contents/data/sky-labels.mjs. `source` = { d3cCommit, earthnowCommit }. */
export function labelsModule(names, dso, source) {
    const lines = [
        "// SPDX-License-Identifier: BSD-3-Clause AND MIT",
        "// Night-sky labels: the constellation names and the deep-sky objects.",
        "// Generated by tools/build-sky.sh; do not edit (docs/development.md \"Night-sky data\").",
        `// Source: d3-celestial by Olaf Frohn, https://github.com/ofrohn/d3-celestial commit ${source.d3cCommit}`,
        "// (data/constellations.json, data/messier.json, data/dsos.bright.json), BSD 3-Clause (CREDITS.md);",
        "// selection and English common names after Earth Now design/stars/labels.py (MIT, Henning Sobota),",
        `// https://github.com/Hensobo/earth-now commit ${source.earthnowCommit}.`,
        "// Positions: degrees, J2000.0, RA in [0, 360), rounded to 3 decimals.",
        "// NAMES: { type: \"name\", key: d3-celestial id (Serpens' second part \"Ser2\"), ra, dec,",
        "//   rank: 1 to 3 (1 = most prominent), text: Latin name }.",
        "// DSO, sorted by magnitude: { type: \"dso\", kind: \"oc\" open cluster | \"gc\" globular cluster |",
        "//   \"gal\" galaxy | \"neb\" nebula | \"pos\" position, ra, dec, mag: visual magnitude,",
        "//   desig: designation shown untranslated (\"\" when the name is the label), name: English common",
        "//   name (\"\" when none), src: dsos.bright.json designation (absent for Messier objects) }.",
        "// The messages for the names and common names are in package/contents/ui/SkyNames.qml.",
        "export const NAMES = [",
        ...names.map((n) => `    ${JSON.stringify(n)},`),
        "];",
        "export const DSO = [",
        ...dso.map((d) => `    ${JSON.stringify(d)},`),
        "];",
    ];
    return lines.join("\n") + "\n";
}

/**
 * The text of package/contents/ui/SkyNames.qml: a QtObject whose `constellations` map (by name
 * key) and `objects` map (by desig, or src when desig is empty; only objects with a common
 * name) hold every name as a literal tr.i18nc(...) call, so tools/extract-messages.sh extracts
 * them. Designations are never messages. `source` as for labelsModule.
 */
export function skyNamesQml(names, dso, source) {
    const q = (s) => JSON.stringify(s);
    const lines = [
        "// SPDX-License-Identifier: BSD-3-Clause AND MIT",
        "// The night sky's names as messages of the package's translation domain: the Latin constellation",
        "// names (by name key) and the English common names of deep-sky objects (by designation), keyed as",
        "// package/contents/data/sky-labels.mjs. Designations (M57, NGC 2264) are not messages.",
        "// Generated by tools/build-sky.sh; do not edit (docs/development.md \"Night-sky data\").",
        `// Source: d3-celestial by Olaf Frohn, commit ${source.d3cCommit}, BSD 3-Clause (CREDITS.md);`,
        `// common names after Earth Now design/stars/labels.py (MIT), commit ${source.earthnowCommit}.`,
        "import QtQuick",
        "import org.kde.ki18n",
        "",
        "QtObject {",
        `    property KI18nContext tr: KI18nContext { translationDomain: ${q(TRANSLATION_DOMAIN)} }`,
        "    readonly property var constellations: ({",
        ...names.map((n) => `        ${q(n.key)}: tr.i18nc(${q(CONSTELLATION_CONTEXT)}, ${q(n.text)}),`),
        "    })",
        "    readonly property var objects: ({",
        ...dso.filter((d) => d.name).map((d) => `        ${q(d.desig || d.src)}: tr.i18nc(${q(OBJECT_CONTEXT)}, ${q(d.name)}),`),
        "    })",
        "}",
    ];
    return lines.join("\n") + "\n";
}
