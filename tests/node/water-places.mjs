// SPDX-License-Identifier: MIT
// Places whose water is known, and how a shader reads a water map there: bilinearly, then through the step from
// 0.25 to 0.75. For the package's fine picture (watermap.test.mjs) and for the water of the detail pack's night
// tiles (tests/pack/water.test.mjs).
import assert from "node:assert/strict";

/** The share of water, 0 to 1, that a shader draws for a value of a water map, 0 to 1. */
export const step = (value) => {
    const t = Math.max(0, Math.min(1, (value - 0.25) / 0.5));
    return t * t * (3 - 2 * t);
};

/** A map of w × h texels at u, v in 0..1, bilinearly; texel(x, y) gives a number. u wraps, v clamps. */
export function bilinear(texel, w, h, u, v) {
    const x = u * w - 0.5, y = v * h - 0.5, x0 = Math.floor(x), y0 = Math.floor(y), fx = x - x0, fy = y - y0;
    const at = (i, j) => texel((i + w) % w, Math.max(0, Math.min(h - 1, j)));
    return (at(x0, y0) * (1 - fx) + at(x0 + 1, y0) * fx) * (1 - fy) + (at(x0, y0 + 1) * (1 - fx) + at(x0 + 1, y0 + 1) * fx) * fy;
}

/**
 * The mean share of water, 0..1, over the texels whose centres lie in a box, of a map of the Earth of width ×
 * width / 2 texels; texel(x, y) gives its value, 0 to 1.
 */
export function boxMean(texel, width, { south, north, west, east }) {
    const height = width / 2;
    let sum = 0, count = 0;
    for (let y = 0; y < height; y++) {
        const lat = 90 - (y + 0.5) * 180 / height;
        if (lat < south || lat > north)
            continue;
        for (let x = 0; x < width; x++) {
            const lon = (x + 0.5) * 360 / width - 180;
            if (lon >= west && lon <= east) {
                sum += step(texel(x, y));
                count++;
            }
        }
    }
    assert.ok(count > 0, "the box holds a texel centre");
    return sum / count;
}

/** Single places, degrees north and east, with the least share of water there or, on dark ones, the most. */
export const PLACES = [
    { name: "the Amazon's mouth", lat: 0.6, lon: -49.4, least: 0.9 },
    { name: "Lake Khanka", lat: 45, lon: 132.4, least: 0.9 },
    { name: "Lake Victoria", lat: -1, lon: 33, least: 0.9 },
    { name: "the Congo", lat: -2.49, lon: 16.2, least: 0.9 },
    { name: "the salt ponds beside the Yellow River's delta", lat: 37.225, lon: 119.108, least: 0.9 },
    { name: "Lake Chad's open pool", lat: 13.058, lon: 14.542, least: 0.9 },
    { name: "Bahía Anegada's bay", lat: -40.292, lon: -62.175, least: 0.9 },
    { name: "the wetlands of Bangladesh", lat: 25.108, lon: 91.108, least: 0.9 },
    { name: "the Salar de Uyuni", lat: -20.25, lon: -67.5, most: 0.1 },
    { name: "the Ross Ice Shelf", lat: -80, lon: -178, most: 0.1 },
    { name: "the Rann of Kutch", lat: 24, lon: 70.5, most: 0.1 },
    { name: "Lake Chad's northern pool", lat: 14, lon: 13.6, most: 0.1 },
    { name: "Lake Eyre", lat: -28.4, lon: 137.3, most: 0.1 },
    { name: "Oahu", lat: 21.5, lon: -158.0, most: 0.1 },
    { name: "Kauai", lat: 22.05, lon: -159.53, most: 0.1 },
    { name: "the dry bed of the eastern Aral Sea", lat: 44.9, lon: 60.8, most: 0.05 },
    { name: "the marsh of Lake Chad's northern pool", lat: 13.8, lon: 13.6, most: 0.05 },
    { name: "the salt flats of the Rann of Kutch", lat: 24.1, lon: 70.8, most: 0.05 },
    { name: "the western Rann of Kutch", lat: 23.99, lon: 68.82, most: 0.05 },
    { name: "the Little Rann of Kutch", lat: 23.4, lon: 71.2, most: 0.05 },
    { name: "the ice off North Greenland", lat: 82.35, lon: -47.55, most: 0.05 },
    { name: "the ice on the Lena delta", lat: 72.33, lon: 126.74, most: 0.05 },
    { name: "Marion Island", lat: -46.9, lon: 37.75, most: 0.05 },
    // Islands only a few texels of the package's picture wide.
    { name: "Niue", lat: -19.07, lon: -169.89, most: 0.3 },
    { name: "Heard Island", lat: -53.1, lon: 73.5, most: 0.35 },
    // Water beside such places.
    { name: "the green eastern basin of the Aral Sea", lat: 44.9, lon: 59.7, least: 0.9 },
    { name: "the western basin of the Aral Sea", lat: 45, lon: 58.6, least: 0.9 },
    { name: "Lake Chad's southern pool", lat: 13.1, lon: 14.4, least: 0.9 },
    { name: "the flooded part of the Rann of Kutch", lat: 24.05, lon: 70.2, least: 0.9 },
    { name: "the sea off Kutch", lat: 22.9, lon: 68.2, least: 0.9 },
    { name: "the sea off North Greenland", lat: 83.4, lon: -48, least: 0.9 },
    { name: "the river water off the Lena delta", lat: 72.9, lon: 130, least: 0.9 },
    { name: "the sea beside Niue", lat: -19.6, lon: -169.3, least: 0.9 },
    // Just west of 180°: sea in the Arctic, where NASA's picture has a pale stripe that tools/day-picture.mjs takes out, and
    // land that reaches 180°.
    { name: "the Arctic Ocean at 85.3° N beside 180°", lat: 85.3, lon: 179.95, least: 0.9 },
    { name: "the Arctic Ocean at 86° N beside 180°", lat: 86, lon: 179.95, least: 0.9 },
    { name: "the North Pole beside 180°", lat: 89.95, lon: 179.95, least: 0.9 },
    { name: "Wrangel Island beside 180°", lat: 71.1, lon: 179.95, most: 0.05 },
    { name: "Chukotka beside 180°", lat: 67.5, lon: 179.95, most: 0.05 },
];

/** Boxes, degrees north and east, with the least or the most of the mean share of water in them. */
export const BOXES = [
    // Ice shelves and islands, which a coarser water map calls sea.
    { name: "the Ross Ice Shelf", south: -82, north: -79, west: -178, east: -165, most: 0.02 },
    { name: "the Ronne Ice Shelf", south: -79, north: -77, west: -65, east: -55, most: 0.02 },
    { name: "the Filchner Ice Shelf", south: -80, north: -79, west: -44, east: -38, most: 0.02 },
    { name: "the Amery Ice Shelf", south: -71.5, north: -70, west: 70, east: 72, most: 0.02 },
    { name: "the Larsen C Ice Shelf", south: -68, north: -67, west: -63.5, east: -61.5, most: 0.02 },
    { name: "the Big Island of Hawaii", south: 19.3, north: 19.9, west: -155.8, east: -155.2, most: 0.02 },
    { name: "Kerguelen's inland", south: -49.4, north: -49.2, west: 68.95, east: 69.25, most: 0.02 },
    // Seas and lakes.
    { name: "the Ross Sea", south: -77, north: -74, west: -178, east: -165, least: 0.98 },
    { name: "the Weddell Sea", south: -74, north: -70, west: -50, east: -30, least: 0.98 },
    { name: "the Pacific south of Hawaii", south: 15, north: 18, west: -160, east: -154, least: 0.98 },
    { name: "the Drake Passage", south: -60, north: -57, west: -70, east: -60, least: 0.98 },
    { name: "the Atlantic on the equator", south: -5, north: 5, west: -30, east: -20, least: 0.98 },
    { name: "the Mediterranean", south: 33.5, north: 35, west: 17, east: 22, least: 0.98 },
    { name: "the Black Sea", south: 42.5, north: 44, west: 32, east: 37, least: 0.98 },
    { name: "Lake Superior off the Keweenaw peninsula", south: 47.6, north: 48.2, west: -88, east: -86.5, least: 0.98 },
    { name: "Lake Victoria", south: -1.6, north: -0.6, west: 32.4, east: 33.6, least: 0.98 },
    { name: "the Caspian Sea", south: 41, north: 43, west: 49.5, east: 51.5, least: 0.98 },
];

/** Says what a place or a box is, for the name of a test. */
export const kind = ({ least }) => (least === undefined ? "dark" : "water");

/** Fails unless a share of water is within the bound of its place or box. */
export function assertWater(share, { least = 0, most = 1 }) {
    assert.ok(share >= least && share <= most, `${share.toFixed(3)}, expected ${least} to ${most}`);
}
