// SPDX-License-Identifier: MIT
//
// The layout of the night sky's names and deep-sky objects for Earth Live: which constellation
// names, object texts, names of the Moon and the planets and object symbols show and where, for a
// camera, an item size and the sky matrix of an instant (sky.mjs skyMatrix). SkyLabels.qml calls
// it once per scheduler update. The bodies' names are this port's addition: they take the object
// texts' rules and tint and win every overlap with another text of the sky. Boxes that something else
// has taken (the space station's marker and label, IssLayer.qml) come before every text.
//
// Ported from Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006, web/index.html lines 1701–1811, buildSkyLabels and
// updateSkyLabels): the text items and their order, the box sizes, the padding, the Earth-edge
// test with a sphere of radius² 1.03, the overlap rule and the opacity k = 0.5 + 0.5 · dark.
// Copyright (c) 2026 Henning Sobota, MIT License. The full licence text is in the repository's
// LICENSE file.
//
// One deviation from upstream: upstream depth-tests its symbol quads, so the Earth cuts a symbol
// per pixel at the limb. A QML Shape cannot be cut per pixel, so a symbol the Earth would cut is
// dropped whole (symbolPlacements). Like the stars, every position is a direction at infinity.
// See docs/renderer.md "Constellations and deep-sky objects".
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "skylayout.mjs" as SkyLayout`. It imports ./camera.mjs and ./astronomy.mjs. No
// top-level await, no `import.meta`, no object spread: qmllint must accept it. Every function is
// pure: no clock reads, no state.
//
// Conventions: lengths in logical pixels of the item (origin top-left, y down), multiplied by
// the label scale `scale` (1 at any desktop scale factor in the wallpaper; tests use 2 to stand
// in for a larger one); positions are J2000.0 (ra, dec) in degrees mapped to Earth-fixed
// directions by the 9-number row-major sky matrix.

import { cameraBasis, frameGeometry } from "./camera.mjs";
import { latLonToVec } from "./astronomy.mjs";

// --- Constants (web/index.html, buildSkyLabels and updateSkyLabels) -----------------------

/** Padding of a text's box in the overlap and screen tests, horizontal and vertical. */
export const LABEL_PAD_X = 4;
export const LABEL_PAD_Y = 2;
/** Distance of an object's text from the object, to the right. */
export const OBJECT_TEXT_OFFSET = 8;
/** Height of a text's box: upstream's ceil(9.5 · 2 · 1.5) / 2. */
export const LABEL_HEIGHT = 14.5;
/** Extra width of a text's box over the text. */
export const LABEL_EXTRA_WIDTH = 1;
/** Side of a symbol's box, centred on the object. */
export const SYMBOL_BOX = 15;
/** Radius² of upstream's sphere for the Earth-edge test of the texts (the atmosphere shell). */
export const EARTH_LABEL_RADIUS2 = 1.03;
/** Radius² of the solid Earth, for the symbols. */
export const EARTH_SYMBOL_RADIUS2 = 1;
/** Opacity of the figure lines at full darkness. */
export const LINE_OPACITY = 0.34;
/** Font size of every text (upstream's 9.5 CSS px). */
export const FONT_SIZE = 9.5;
/** Letter spacing per font size: names, object texts. */
export const NAME_TRACKING = 0.16;
export const OBJECT_TRACKING = 0.03;
/** Symbol radius and stroke width (upstream's 4.2 and 1.1 at its atlas scale). */
export const SYMBOL_RADIUS = 4.2;
export const SYMBOL_STROKE = 1.1;

/** Order of the texts: lower first. Names rank · 10; objects 15 or 35 + 0.1 · magnitude. */
export const ORDER_PER_RANK = 10;
export const ORDER_NAMED_OBJECT = 15;
export const ORDER_DESIGNATION_OBJECT = 35;
export const ORDER_PER_MAGNITUDE = 0.1;
/** Priority of the names of the Moon and the planets: below every constellation rank, so they win overlaps with other sky texts. */
export const ORDER_BODY = 0;
/** Priority step between the bodies' names, in the order of their anchors. */
export const ORDER_PER_BODY = 0.1;

/** Tints (sRGB, alpha): names by rank 1–3, object texts with and without a common name, symbols. */
export const NAME_RGB = Object.freeze([0.56, 0.68, 0.92]);
export const NAME_ALPHA = Object.freeze([0, 0.95, 0.8, 0.62]);
export const OBJECT_RGB = Object.freeze([0.9, 0.82, 0.66]);
export const OBJECT_NAMED_ALPHA = 0.85;
export const OBJECT_DESIGNATION_ALPHA = 0.6;
export const SYMBOL_ALPHA = 0.85;
/** The figure lines' colour, 0x7f9bd0. */
export const LINE_RGB = Object.freeze([0x7f / 255, 0x9b / 255, 0xd0 / 255]);

// --- Helpers ----------------------------------------------------------------------------

function finite(name, value) {
    if (typeof value !== "number" || !Number.isFinite(value))
        throw new TypeError("skylayout: " + name + " must be a finite number, got " + value);
}

function checkView(view) {
    if (!view || typeof view !== "object")
        throw new TypeError("skylayout: view must be an object");
    if (!view.camera || typeof view.camera !== "object")
        throw new TypeError("skylayout: view.camera must be camera parameters");
    finite("view.width", view.width);
    finite("view.height", view.height);
    finite("view.scale", view.scale);
    const m = view.skyMatrix;
    if (!m || m.length !== 9)
        throw new TypeError("skylayout: view.skyMatrix must be 9 finite numbers");
    for (let i = 0; i < 9; ++i)
        finite("view.skyMatrix[" + i + "]", m[i]);
}

/**
 * The projection of a view: a function from (ra, dec) to { ef, x, y } (ef the direction's
 * component along the view direction, x and y in item pixels, meaningful for ef > 0), and a
 * function telling whether the view ray through an item pixel hits a sphere of radius² r2.
 */
function projection(view) {
    const cam = cameraBasis(view.camera);
    const frame = frameGeometry(view.camera, view.width, view.height);
    const f = frame.focal, cx = frame.centerX, cy = frame.centerY;
    const F = cam.forward, R = cam.right, U = cam.up, P = cam.position, m = view.skyMatrix;
    const pp = P.x * P.x + P.y * P.y + P.z * P.z;
    return {
        project: (ra, dec) => {
            const v = latLonToVec(dec, ra);
            const ex = m[0] * v.x + m[1] * v.y + m[2] * v.z;
            const ey = m[3] * v.x + m[4] * v.y + m[5] * v.z;
            const ez = m[6] * v.x + m[7] * v.y + m[8] * v.z;
            const ef = ex * F.x + ey * F.y + ez * F.z;
            return {
                ef: ef,
                x: cx + (ex * R.x + ey * R.y + ez * R.z) / ef * f,
                y: cy - (ex * U.x + ey * U.y + ez * U.z) / ef * f,
            };
        },
        // Upstream's test: with the unit ray d and the camera position P, the ray hits the
        // sphere when b = P · d < 0 and b² − (|P|² − r2) > 0.
        hits: (x, y, r2) => {
            const a = (x - cx) / f, b = (cy - y) / f;
            const dx = F.x + a * R.x + b * U.x, dy = F.y + a * R.y + b * U.y, dz = F.z + a * R.z + b * U.z;
            const bb = (P.x * dx + P.y * dy + P.z * dz) / Math.sqrt(dx * dx + dy * dy + dz * dz);
            return bb < 0 && bb * bb - (pp - r2) > 0;
        },
    };
}

// --- Opacity ----------------------------------------------------------------------------

/** Upstream's opacity of the texts and symbols: 0.5 + 0.5 · dark, dark clamped to [0, 1]. */
export function labelOpacity(dark) {
    const d = typeof dark === "number" && !Number.isNaN(dark) ? Math.max(0, Math.min(1, dark)) : 0;
    return 0.5 + 0.5 * d;
}

/** Upstream's opacity of the figure lines: LINE_OPACITY · labelOpacity(dark). */
export function lineOpacity(dark) {
    return LINE_OPACITY * labelOpacity(dark);
}

// --- Texts ------------------------------------------------------------------------------

/**
 * The text items in upstream's construction order: every constellation name, then per
 * deep-sky object its text ([designation, common name] joined by a space; objects without
 * either have none). Each is { id, ra, dec, text, centre, order, kind, rank, named, rgb, alpha }:
 * id "name:<key>" or "dso:<desig || src>", kind "name" or "object", centre true for names
 * (the box is centred on the anchor; object texts start right of it), rank the name's rank
 * (0 for objects), named whether an object has a common name (true for names).
 *
 * translations: { constellations, objects } of SkyNames.qml (the messages keyed by name key and
 * by desig || src), or null for the English texts of the data. A common name is looked up only
 * for an object that has one; designations are never looked up.
 */
export function textItems(names, dso, translations) {
    const out = [];
    for (const n of names) {
        const translated = translations ? translations.constellations[n.key] : undefined;
        out.push({
            id: "name:" + n.key,
            ra: n.ra,
            dec: n.dec,
            text: typeof translated === "string" && translated !== "" ? translated : n.text,
            centre: true,
            order: n.rank * ORDER_PER_RANK,
            kind: "name",
            rank: n.rank,
            named: true,
            rgb: NAME_RGB,
            alpha: NAME_ALPHA[n.rank] !== undefined ? NAME_ALPHA[n.rank] : NAME_ALPHA[3],
        });
    }
    for (const d of dso) {
        const key = d.desig || d.src;
        let common = "";
        if (d.name) {
            const translated = translations ? translations.objects[key] : undefined;
            common = typeof translated === "string" && translated !== "" ? translated : d.name;
        }
        const text = [d.desig, common].filter(Boolean).join(" ");
        if (!text)
            continue;
        const named = !!d.name;
        out.push({
            id: "dso:" + key,
            ra: d.ra,
            dec: d.dec,
            text: text,
            centre: false,
            order: (named ? ORDER_NAMED_OBJECT : ORDER_DESIGNATION_OBJECT) + ORDER_PER_MAGNITUDE * d.mag,
            kind: "object",
            rank: 0,
            named: named,
            rgb: OBJECT_RGB,
            alpha: named ? OBJECT_NAMED_ALPHA : OBJECT_DESIGNATION_ALPHA,
        });
    }
    return out;
}

/** The English names of the Moon and the planets, by body id (skybodies.mjs SKY_BODY_IDS). */
export const BODY_NAMES = Object.freeze({
    moon: "Moon", mercury: "Mercury", venus: "Venus", mars: "Mars", jupiter: "Jupiter", saturn: "Saturn",
    uranus: "Uranus", neptune: "Neptune",
});

/** The bodies' ids in the order of skybodies.mjs SKY_BODY_IDS. */
export const BODY_NAME_IDS = Object.freeze(Object.keys(BODY_NAMES));

/**
 * The text items of the names of the Moon and the planets, one per anchor of skybodies.mjs
 * bodyLabelAnchors ({ id, ra, dec, shown, offsetPx }), in the anchors' order. Each is a textItems()
 * item with id "body:<id>", kind "body", centre false (the text starts right of the anchor), the
 * object texts' tint (OBJECT_RGB, OBJECT_NAMED_ALPHA), order ORDER_BODY + ORDER_PER_BODY · index
 * (the bodies win overlaps against every other text), shown as the anchor's, and offset: how far
 * right of the anchor the text starts, OBJECT_TEXT_OFFSET · scale + offsetPx (item pixels; the
 * Moon's text clears its disc). translations: SkyBodyNames.qml's bodies (the messages keyed by body
 * id), or null for the English names.
 */
export function bodyTextItems(anchors, translations, scale) {
    const s = scale === undefined ? 1 : scale;
    finite("scale", s);
    const out = [];
    for (let i = 0; i < anchors.length; ++i) {
        const a = anchors[i];
        const translated = translations ? translations[a.id] : undefined;
        const english = BODY_NAMES[a.id] !== undefined ? BODY_NAMES[a.id] : a.id;
        const offsetPx = typeof a.offsetPx === "number" && Number.isFinite(a.offsetPx) ? a.offsetPx : 0;
        out.push({
            id: "body:" + a.id,
            ra: a.ra,
            dec: a.dec,
            text: typeof translated === "string" && translated !== "" ? translated : english,
            centre: false,
            order: ORDER_BODY + ORDER_PER_BODY * i,
            kind: "body",
            rank: 0,
            named: true,
            rgb: OBJECT_RGB,
            alpha: OBJECT_NAMED_ALPHA,
            offset: OBJECT_TEXT_OFFSET * s + offsetPx,
            shown: a.shown === true,
        });
    }
    return out;
}

/** Checks a list of boxes [x0, y0, x1, y1]. */
function checkBoxes(boxes) {
    if (!Array.isArray(boxes))
        throw new TypeError("taken must be a list of boxes [x0, y0, x1, y1]");
    boxes.forEach((box, i) => {
        if (!Array.isArray(box) || box.length !== 4)
            throw new TypeError("taken[" + i + "] must be a box [x0, y0, x1, y1]");
        box.forEach((v) => finite("taken[" + i + "]", v));
    });
}

// --- Layout -----------------------------------------------------------------------------

/**
 * Which texts show and where. items: textItems(); widths: the drawn width of each item's text
 * (item pixels, same order); view: { camera (camera.mjs parameters), width, height (item
 * pixels), skyMatrix (sky.mjs skyMatrix), scale (the label scale) }; taken: boxes [x0, y0, x1, y1]
 * (item pixels) that are taken before any text, none when left out.
 *
 * An item that is not centred starts OBJECT_TEXT_OFFSET · scale right of its anchor, or its own
 * `offset` (item pixels) when it has one (bodyTextItems).
 *
 * Returns per item { show, x, y, w, h, reason }: the box (top-left, size) and, when hidden, the
 * first rule that hid it, tested in order of priority (lower order first, ties in input order):
 * "hidden" (the item has shown: false: its body is not drawn), "behind" (the anchor is behind the
 * camera), "offscreen" (the padded box lies entirely off the item), "earth" (the view ray of the
 * left end, middle or right end of the box's middle line hits the sphere of radius²
 * EARTH_LABEL_RADIUS2) or "overlap" (the padded box overlaps one already taken). A shown text
 * takes its padded box; reason is null.
 */
export function layoutLabels(items, widths, view, taken = []) {
    checkView(view);
    checkBoxes(taken);
    const s = view.scale, W = view.width, H = view.height;
    const proj = projection(view);
    const h = LABEL_HEIGHT * s, padX = LABEL_PAD_X * s, padY = LABEL_PAD_Y * s;
    const out = [];
    for (let i = 0; i < items.length; ++i) {
        const width = widths[i];
        finite("widths[" + i + "]", width);
        out.push({ show: false, x: 0, y: 0, w: width + LABEL_EXTRA_WIDTH * s, h: h, reason: "behind" });
    }
    const order = items.map((it, i) => i);
    order.sort((i, j) => items[i].order - items[j].order || i - j);
    const boxes = taken.slice();
    for (const i of order) {
        const it = items[i], box = out[i];
        if (it.shown === false) {
            box.reason = "hidden";
            continue;
        }
        const p = proj.project(it.ra, it.dec);
        if (!(p.ef > 0))
            continue;
        const offset = typeof it.offset === "number" ? it.offset : OBJECT_TEXT_OFFSET * s;
        box.x = it.centre ? p.x - box.w / 2 : p.x + offset;
        box.y = p.y - h / 2;
        const x0 = box.x - padX, x1 = box.x + box.w + padX, y0 = box.y - padY, y1 = box.y + h + padY;
        if (!(x1 > 0 && x0 < W && y1 > 0 && y0 < H)) {
            box.reason = "offscreen";
            continue;
        }
        const ym = (y0 + y1) / 2;
        if (proj.hits(x0, ym, EARTH_LABEL_RADIUS2) || proj.hits((x0 + x1) / 2, ym, EARTH_LABEL_RADIUS2)
            || proj.hits(x1, ym, EARTH_LABEL_RADIUS2)) {
            box.reason = "earth";
            continue;
        }
        if (boxes.some((t) => x0 < t[2] && x1 > t[0] && y0 < t[3] && y1 > t[1])) {
            box.reason = "overlap";
            continue;
        }
        boxes.push([x0, y0, x1, y1]);
        box.show = true;
        box.reason = null;
    }
    return out;
}

/**
 * Which deep-sky symbols show and where: per object of dso { show, x, y } with (x, y) the
 * object's place in item pixels. A symbol shows when the object is in front of the camera, its
 * box (side SYMBOL_BOX · scale, centred on the object) intersects the item, and none of the box's
 * four corners and centre has a view ray that hits the solid Earth (radius² EARTH_SYMBOL_RADIUS2).
 * Symbols have no overlap rule.
 */
export function symbolPlacements(dso, view) {
    checkView(view);
    const W = view.width, H = view.height, half = SYMBOL_BOX * view.scale / 2;
    const proj = projection(view);
    const r2 = EARTH_SYMBOL_RADIUS2;
    return dso.map((d) => {
        const p = proj.project(d.ra, d.dec);
        if (!(p.ef > 0))
            return { show: false, x: 0, y: 0 };
        const x = p.x, y = p.y;
        const show = x + half > 0 && x - half < W && y + half > 0 && y - half < H
            && !proj.hits(x, y, r2)
            && !proj.hits(x - half, y - half, r2) && !proj.hits(x + half, y - half, r2)
            && !proj.hits(x - half, y + half, r2) && !proj.hits(x + half, y + half, r2);
        return { show: show, x: x, y: y };
    });
}
