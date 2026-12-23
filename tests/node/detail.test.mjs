// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/detail.mjs, the detail window of the close views: which window belongs
// to a place, the move rule and its hysteresis for columns and rows (also across ±180°), the windows of
// one revolution, the centre of the ground in view, and when a view shows tiles at all.
import { test } from "node:test";
import assert from "node:assert/strict";

import * as detail from "../../package/contents/ui/detail.mjs";
import { VIEWS } from "../../package/contents/ui/camera.mjs";

const LANDSCAPE = [3840, 2160], PORTRAIT = [2160, 3840];
const at = (view, lat, lon, more) => ({ ...VIEWS[view], lat, lon, ...more });
const wrap180 = (a) => ((a % 360) + 540) % 360 - 180;
const windowAt = (lat, lon, current = null) => detail.windowFor({ lat, lon }, current);

// --- The tiles --------------------------------------------------------------------------

test("a complete folder holds 18 day and 18 night tiles", () => {
    const names = detail.folderFiles();
    assert.equal(names.length, 36);
    assert.equal(new Set(names).size, 36);
    for (const map of ["day", "night"])
        for (let col = 0; col < 6; col++)
            for (let row = 0; row < 3; row++)
                assert.ok(names.includes(`${map}-${col}-${row}.ktx`), `${map} ${col} ${row}`);
});

// --- The window of a place ---------------------------------------------------------------

test("every place lies in its window, whose four tiles stay on the map", () => {
    for (let lat = -90; lat <= 90; lat += 5) {
        for (let lon = -180; lon <= 180; lon += 5) {
            const tiles = detail.tilesOf(windowAt(lat, lon)), place = `${lat}, ${lon}`;
            assert.deepEqual(tiles.map(t => t.slot).sort(), [0, 1, 2, 3], place);
            for (const t of tiles) {
                assert.ok(Number.isInteger(t.col) && t.col >= 0 && t.col <= 5, place);
                assert.ok(Number.isInteger(t.row) && t.row >= 0 && t.row <= 2, place);
                assert.equal(t.slot, t.col % 2 + 2 * (t.row % 2), place);
            }
            const col = Math.floor((lon + 180) / 60) % 6, row = Math.min(2, Math.floor((90 - lat) / 60));
            assert.ok(tiles.some(t => t.col === col && t.row === row), `the tile of ${place}`);
        }
    }
});

test("windows at ±180° and at the poles", () => {
    // Columns 5 and 0 meet at ±180°.
    assert.deepEqual(windowAt(20, 178), { col: 5, row: 0 });
    assert.deepEqual(windowAt(20, -178), { col: 5, row: 0 });
    assert.deepEqual(detail.tilesOf({ col: 5, row: 0 }).map(t => t.col), [5, 0, 5, 0]);
    assert.equal(windowAt(90, 0).row, 0);
    assert.equal(windowAt(-90, 0).row, 1);
    assert.deepEqual(detail.tilesOf({ col: 2, row: 1 }).map(t => t.row), [1, 1, 2, 2]);
});

// --- The move rule ------------------------------------------------------------------------

test("a window moves once its centre is more than 8° beyond the next window's midline", () => {
    for (let col = 0; col < 6; col++) {
        const current = { col, row: 0 }, centre = (col + 1) * 60 - 180;
        for (const side of [1, -1]) {
            // The midline between the two windows' centres is 30° from this one's.
            assert.equal(windowAt(20, wrap180(centre + side * 38), current), current, `column ${col} stays`);
            assert.deepEqual(windowAt(20, wrap180(centre + side * 38.01), current), { col: (col + side + 6) % 6, row: 0 }, `column ${col} moves`);
        }
    }
    const north = { col: 2, row: 0 }, south = { col: 2, row: 1 };
    assert.equal(windowAt(-8, 0, north), north);
    assert.deepEqual(windowAt(-8.01, 0, north), south);
    assert.equal(windowAt(8, 0, south), south);
    assert.deepEqual(windowAt(8.01, 0, south), north);
    // Both at once, and a jump to the other side of the globe.
    assert.deepEqual(windowAt(-20, 60, north), { col: 3, row: 1 });
    assert.deepEqual(windowAt(-25, 134, north), { col: 4, row: 1 });
});

test("a centre that swings over a midline keeps its window", () => {
    let win = windowAt(20, 28);
    for (const lon of [31, 29, 36, 24, 37, -1, 38])
        assert.equal(windowAt(20, lon, win), win, `longitude ${lon}`);
    win = windowAt(20, 178);
    for (const lon of [-179, 179, -143, 143, -180, 180])
        assert.equal(windowAt(20, lon, win), win, `longitude ${lon}`);
    win = windowAt(1, 0);
    for (const lat of [-1, 1, -8, 5, -7])
        assert.equal(windowAt(lat, 0, win), win, `latitude ${lat}`);
});

test("one revolution shows six windows of two new tile positions each, without a flip back", () => {
    for (const view of ["closeUp", "horizon"]) {
        for (const lat of [0, 50.09, -35]) {
            for (const size of [LANDSCAPE, PORTRAIT]) {
                for (const direction of [1, -1]) {
                    let win = null, windows = 0, replaced = 0;
                    const seen = [];
                    // Half a revolution to settle, then one.
                    for (let i = 0; i <= 2160; i++) {
                        const lon = wrap180(direction * i * 0.25 + 7);
                        const next = detail.windowFor(detail.detailTarget(at(view, lat, lon), ...size), win);
                        if (next !== win && win !== null && i > 720) {
                            const old = detail.tilesOf(win).map(t => t.col + "/" + t.row);
                            windows += 1;
                            replaced += detail.tilesOf(next).filter(t => !old.includes(t.col + "/" + t.row)).length;
                            seen.push(next.col + "/" + next.row);
                        }
                        win = next;
                    }
                    const tag = `${view} ${lat} ${size} ${direction}`;
                    assert.equal(windows, 6, tag);
                    assert.equal(replaced, 12, tag);
                    assert.equal(new Set(seen).size, 6, tag + ": every window once");
                }
            }
        }
    }
});

// --- The centre ---------------------------------------------------------------------------

test("the centre lies ahead of the camera's place in Horizon", () => {
    for (const size of [LANDSCAPE, PORTRAIT]) {
        for (const lat of [0, 20, 50.09, -35]) {
            const north = detail.detailTarget(at("horizon", lat, 14), ...size);
            assert.ok(north.lat > lat + 4 && north.lat < lat + 25, `${size} ${lat}: ${north.lat}`);
            assert.ok(Math.abs(wrap180(north.lon - 14)) < 1, `${size} ${lat}: ${north.lon}`);
        }
        const east = detail.detailTarget(at("horizon", 0, 14, { heading: 90 }), ...size);
        assert.ok(east.lon > 18 && Math.abs(east.lat) < 1, `${size} east: ${east.lat}, ${east.lon}`);
    }
});

test("without ground in view the centre is the ground below the camera", () => {
    // Looking away from the Earth, and a view without a size.
    const away = at("horizon", 12, 190, { pitch: 170 });
    assert.deepEqual(detail.detailTarget(away, ...LANDSCAPE), { lat: 12, lon: -170 });
    assert.deepEqual(detail.detailTarget(at("closeUp", 12, 34), 0, 0), { lat: 12, lon: 34 });
});

test("a place near a pole has one stable window", () => {
    for (const view of ["closeUp", "horizon"]) {
        for (const lat of [75, 89, 90, -75, -89, -90]) {
            const target = detail.detailTarget(at(view, lat, 10), ...LANDSCAPE);
            const win = detail.windowFor(target, null);
            assert.equal(win.row, lat > 0 ? 0 : 1, `${view} ${lat}`);
            for (let i = 0; i < 4; i++)
                assert.equal(detail.windowFor(target, win), win, `${view} ${lat}`);
        }
    }
});

// --- When a view shows tiles ------------------------------------------------------------------

test("tiles are wanted only in close views of the Earth and in slow orbits", () => {
    const view = { tiles: true, base: "file:///tiles/", body: "earth", mapsBody: "earth", earthMoon: false, issView: "",
        zoom: 2.2, motion: "fixed", orbitSpeed: 0.4 };
    const wanted = (more) => detail.windowWanted({ ...view, ...more });
    assert.equal(wanted({}), true);
    assert.equal(wanted({ zoom: 1.5 }), false);
    assert.equal(wanted({ zoom: 1.51 }), true);
    for (const [speed, shown] of [[0.4, true], [1, true], [-1, true], [1.01, false], [-1.01, false], [3, false]])
        assert.equal(wanted({ motion: "orbit", orbitSpeed: speed }), shown, `orbit at ${speed}`);
    for (const motion of ["sun", "fixed"])
        assert.equal(wanted({ motion, orbitSpeed: 3 }), true, motion);
    assert.equal(wanted({ body: "mars" }), false);
    assert.equal(wanted({ mapsBody: "" }), false, "a body change is pending");
    assert.equal(wanted({ earthMoon: true }), false);
    assert.equal(wanted({ issView: "issChase" }), false);
    assert.equal(wanted({ issView: "issAbove" }), false);
    assert.equal(wanted({ base: "" }), false);
    assert.equal(wanted({ tiles: false }), false);
});
