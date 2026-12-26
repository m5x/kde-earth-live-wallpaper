// SPDX-License-Identifier: MIT
//
// The detail window of the Earth's close views: which 2×2 tiles of NASA's full-resolution day and
// night maps belong to a view, and when a view shows tiles at all. The maps are cut into 6 columns
// and 3 rows of 60° × 60°: column 0 begins at 180° W and the columns count eastward, row 0 begins at
// 90° N and the rows count southward. Every function is pure: no clock, no I/O, no QML globals.
// DetailTiles.qml loads and commits the tiles, and EarthView.qml holds the small relief picture in place
// of the fine one beside them; shaders/earth.frag samples both. See docs/renderer.md "The detail window".
//
// Deviations from Earth Now (https://github.com/Hensobo/earth-now), whose "Ultra" level shows a
// window of 80° × 80°: the centre is the weighted mean of the ground in view, not the ground at the
// look direction or below the camera; and the rows stay on the map, so a view near a pole keeps one
// window.
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "detail.mjs" as Detail`. It imports cameraBasis and frameGeometry from ./camera.mjs and
// CLOSE_ZOOM from ./clouds.mjs, and nothing else.
import { cameraBasis, frameGeometry } from "./camera.mjs";
import { CLOSE_ZOOM } from "./clouds.mjs";

// --- The tiles ------------------------------------------------------------------------

/** Columns and rows of the tiles, and a tile's extent in degrees. */
export const COLUMNS = 6;
export const ROWS = 3;
export const TILE_DEG = 60;

/** Texels of the neighbouring tiles around each tile: the day map's and the night map's. */
export const DAY_GUTTER = 4;
export const NIGHT_GUTTER = 3;

/**
 * The detail pack (docs/development.md "The detail pack"): its package id, and the folder of its tiles, whose
 * number is the format's version.
 */
export const PACK_ID = "io.github.m5x.earthlive.detail";
export const TILES_FOLDER = "contents/tiles-1";

/** The file of a tile: map "day" or "night", its column and its row. */
export function tileFile(map, col, row) {
    return map + "-" + col + "-" + row + ".ktx";
}

/** The names of the 36 files of a complete folder. */
export function folderFiles() {
    const names = [];
    for (const map of ["day", "night"])
        for (let row = 0; row < ROWS; row++)
            for (let col = 0; col < COLUMNS; col++)
                names.push(tileFile(map, col, row));
    return names;
}

// --- When a view shows tiles -----------------------------------------------------------

/** The fastest orbit that shows tiles, degrees per second in either direction. */
export const MAX_ORBIT_SPEED = 1;

/**
 * Whether a view shows detail tiles, if their folder can be used. view = {
 *   tiles: the tiles are switched on, base: their folder's URL as a string ("" for none),
 *   body, mapsBody: the body drawn and the body whose maps are held,
 *   earthMoon: the Earth & Moon view is shown, issView: the ISS view shown ("" for none),
 *   zoom: the zoom of the camera the view is at or flies to,
 *   motion, orbitSpeed: the motion in effect and its safe orbit speed in degrees per second }.
 */
export function windowWanted(view) {
    return view.tiles === true && view.base !== ""
        && view.body === "earth" && view.mapsBody === "earth" && !view.earthMoon && view.issView === ""
        && view.zoom > CLOSE_ZOOM
        && (view.motion !== "orbit" || Math.abs(view.orbitSpeed) <= MAX_ORBIT_SPEED);
}

// --- The window -----------------------------------------------------------------------

/** How far the centre may go beyond the midline of the neighbouring window, degrees. */
export const HYSTERESIS_DEG = 8;

const DEG = Math.PI / 180;
/** Rays per axis of the grid that samples the ground in view. */
const GRID = 9;
/** Width of the 8K maps in texels, against which the ground in view is weighted. */
const MAP_WIDTH = 8192;
/** The equator, the midline between the window of the rows 0 and 1 and the one of the rows 1 and 2. */
const ROW_MIDLINE = 0;

const wrap180 = (a) => ((a % 360) + 540) % 360 - 180;

/**
 * The centre { lat, lon } of the ground that a view of width × height device pixels shows largest, for
 * the camera params (camera.mjs): the mean direction of the ground points of a 9 × 9 grid of rays, each
 * weighted by its scale: screen pixels per texel of the 8K maps, at most 4, less 0.5, so that ground drawn
 * with two texels or more a pixel counts nothing. Where no ray gives a weight it is the ground below the
 * camera.
 */
export function detailTarget(params, width, height) {
    const cam = cameraBasis(params), frame = frameGeometry(params, width, height);
    const o = cam.position, f = cam.forward, r = cam.right, u = cam.up;
    const outside = o.x * o.x + o.y * o.y + o.z * o.z - 1;
    let x = 0, y = 0, z = 0;
    for (let j = 0; j < GRID; j++) {
        for (let i = 0; i < GRID; i++) {
            const a = ((i + 0.5) / GRID * width - frame.centerX) / frame.focal;
            const b = (frame.centerY - (j + 0.5) / GRID * height) / frame.focal;
            const dx = f.x + a * r.x + b * u.x, dy = f.y + a * r.y + b * u.y, dz = f.z + a * r.z + b * u.z;
            const length = Math.hypot(dx, dy, dz);
            const along = -(o.x * dx + o.y * dy + o.z * dz) / length, disc = along * along - outside;
            if (!(along > 0 && disc > 0))
                continue;
            const distance = along - Math.sqrt(disc), t = distance / length;
            // Texels per pixel along the ground, seen face on.
            const texels = distance / frame.focal * MAP_WIDTH / (2 * Math.PI);
            const weight = Math.max(0, Math.min(4, 1 / Math.max(texels, 1e-6)) - 0.5);
            x += (o.x + dx * t) * weight;
            y += (o.y + dy * t) * weight;
            z += (o.z + dz * t) * weight;
        }
    }
    const n = Math.hypot(x, y, z);
    if (!(n > 1e-9))
        return { lat: params.lat, lon: wrap180(params.lon) };
    return { lat: Math.asin(Math.max(-1, Math.min(1, y / n))) / DEG, lon: Math.atan2(-z, x) / DEG };
}

/**
 * The window { col, row } (its north-west tile) for a centre: the one whose own centre lies nearest.
 * current, the window shown until now or null, stays (the same object) until the centre is more than
 * HYSTERESIS_DEG beyond the midline towards the next column or row. Columns wrap at ±180°; row is 0 or 1,
 * so the window never leaves the map.
 */
export function windowFor(target, current) {
    const col = ((Math.round((target.lon + 180) / TILE_DEG) - 1) % COLUMNS + COLUMNS) % COLUMNS;
    const row = target.lat >= ROW_MIDLINE ? 0 : 1;
    if (!current)
        return { col, row };
    const east = wrap180(target.lon + 180 - (current.col + 1) * TILE_DEG);
    const keepCol = Math.abs(east) <= TILE_DEG / 2 + HYSTERESIS_DEG;
    const keepRow = current.row === 0 ? target.lat >= ROW_MIDLINE - HYSTERESIS_DEG : target.lat <= ROW_MIDLINE + HYSTERESIS_DEG;
    if (keepCol && keepRow)
        return current;
    return { col: keepCol ? current.col : col, row: keepRow ? current.row : row };
}

/**
 * The four tiles of a window: [{ slot, col, row }]. The slot, (column mod 2) + 2 (row mod 2), is the
 * tile's sampler in the shader; a tile keeps it in every window it belongs to.
 */
export function tilesOf(win) {
    const tiles = [];
    for (let r = 0; r < 2; r++) {
        for (let c = 0; c < 2; c++) {
            const col = (win.col + c) % COLUMNS, row = win.row + r;
            tiles.push({ slot: col % 2 + 2 * (row % 2), col, row });
        }
    }
    return tiles;
}
