// SPDX-License-Identifier: MIT
// The ocean mask, the blue channel of the shipped package/contents/textures/normal-specular.png
// (tools/build-textures.sh): land on the Antarctic ice shelves, on other ice, on dry lake beds and on
// islands, water on the open ocean, in seas, in lakes and beside that land; and the correction that makes it so (tools/ocean-mask.mjs)
// on the shipped maps and on small synthetic ones.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { GL_COMPRESSED_SRGB_S3TC_DXT1_EXT, GL_RGB, encodeBc1 } from "../../tools/bc1.mjs";
import { correctOceanMask } from "../../tools/ocean-mask.mjs";
import { ktx1 } from "../../tools/sky/milkyway.mjs";
import { readPng } from "./sky-files.mjs";

const WIDTH = 2048, HEIGHT = 1024;
const texture = (name) => readFileSync(fileURLToPath(new URL("../../package/contents/textures/" + name, import.meta.url)));
const png = readPng(texture("normal-specular.png")), dayKtx = texture("day.ktx");

/** The byte offset of the RGB texel that contains a place (degrees, north and east positive). */
const texelAt = (lat, lon) => 3 * (Math.floor((90 - lat) / 180 * HEIGHT) * WIDTH + Math.floor((lon + 180) / 360 * WIDTH));

/** The mean of the shipped mask, 0..1, over the texels whose centres lie in a box. */
function boxMean({ south, north, west, east }) {
    let sum = 0, count = 0;
    for (let y = 0; y < HEIGHT; y++) {
        const lat = 90 - (y + 0.5) * 180 / HEIGHT;
        if (lat < south || lat > north)
            continue;
        for (let x = 0; x < WIDTH; x++) {
            const lon = (x + 0.5) * 360 / WIDTH - 180;
            if (lon >= west && lon <= east) {
                sum += png.px[3 * (y * WIDTH + x) + 2];
                count++;
            }
        }
    }
    assert.ok(count > 0, "the box holds a texel centre");
    return sum / count / 255;
}

test("the relief and ocean map has 2048×1024 texels", () => {
    assert.deepEqual([png.w, png.h], [WIDTH, HEIGHT]);
});

for (const box of [
    { name: "the Ross Ice Shelf", south: -82, north: -79, west: -178, east: -165, most: 0.02 },
    { name: "the Ronne Ice Shelf", south: -79, north: -77, west: -65, east: -55, most: 0.02 },
    { name: "the Filchner Ice Shelf", south: -80, north: -79, west: -44, east: -38, most: 0.02 },
    { name: "the Amery Ice Shelf", south: -71.5, north: -70, west: 70, east: 72, most: 0.02 },
    { name: "the Larsen C Ice Shelf", south: -68, north: -67, west: -63.5, east: -61.5, most: 0.02 },
    { name: "the Big Island of Hawaii", south: 19.3, north: 19.9, west: -155.8, east: -155.2, most: 0.02 },
    { name: "Kerguelen", south: -49.5, north: -49.1, west: 69, east: 69.7, most: 0.15 },
]) {
    test(`${box.name} is land in the shipped mask`, () => {
        const mean = boxMean(box);
        assert.ok(mean <= box.most, `mean ${mean.toFixed(3)}, at most ${box.most}`);
    });
}

for (const [name, lat, lon, most] of [
    ["Oahu", 21.5, -158.0, 0.1],
    ["Kauai", 22.05, -159.53, 0.1],
    ["the dry bed of the eastern Aral Sea", 44.9, 60.8, 0.05],
    ["the marsh of Lake Chad's northern pool", 13.8, 13.6, 0.05],
    ["the Rann of Kutch", 24.1, 70.8, 0.05],
    ["the western Rann of Kutch", 23.99, 68.82, 0.05],
    ["the Little Rann of Kutch", 23.4, 71.2, 0.05],
    ["the ice off North Greenland", 82.35, -47.55, 0.05],
    ["the ice on the Lena delta", 72.33, 126.74, 0.05],
    // Islands that fill only a part of their texel.
    ["Niue", -19.07, -169.89, 0.3],
    ["Heard Island", -53.1, 73.5, 0.35],
    ["Marion Island", -46.83, 37.8, 0.7],
]) {
    test(`${name} is land in the shipped mask`, () => {
        const mask = png.px[texelAt(lat, lon) + 2] / 255;
        assert.ok(mask <= most, `mask ${mask.toFixed(3)}, at most ${most}`);
    });
}

for (const [name, lat, lon] of [
    ["the green eastern basin of the Aral Sea", 44.9, 59.7],
    ["the western basin of the Aral Sea", 45, 58.6],
    ["Lake Chad's southern pool", 13.1, 14.4],
    ["the flooded part of the Rann of Kutch", 24.05, 70.2],
    ["the sea off Kutch", 22.9, 68.2],
    ["the sea off North Greenland", 83.4, -48],
    ["the river water off the Lena delta", 72.9, 130],
    ["the sea beside Niue", -19.6, -169.3],
]) {
    test(`${name} is water in the shipped mask`, () => {
        const mask = png.px[texelAt(lat, lon) + 2] / 255;
        assert.ok(mask >= 0.9, `mask ${mask.toFixed(3)}`);
    });
}

for (const box of [
    { name: "the Ross Sea", south: -77, north: -74, west: -178, east: -165 },
    { name: "the Weddell Sea", south: -74, north: -70, west: -50, east: -30 },
    { name: "the Pacific south of Hawaii", south: 15, north: 18, west: -160, east: -154 },
    { name: "the Drake Passage", south: -60, north: -57, west: -70, east: -60 },
    { name: "the Atlantic on the equator", south: -5, north: 5, west: -30, east: -20 },
    { name: "the Mediterranean", south: 33.5, north: 35, west: 17, east: 22 },
    { name: "the Black Sea", south: 42.5, north: 44, west: 32, east: 37 },
    { name: "Lake Superior", south: 47.4, north: 48.2, west: -88.5, east: -86.5 },
    { name: "Lake Victoria", south: -1.6, north: -0.6, west: 32.4, east: 33.6 },
    { name: "the Caspian Sea", south: 41, north: 43, west: 49.5, east: 51.5 },
]) {
    test(`${box.name} is water in the shipped mask`, () => {
        const mean = boxMean(box);
        assert.ok(mean >= 0.98, `mean ${mean.toFixed(3)}`);
    });
}

test("the shipped map is corrected from the shipped day map", () => {
    const again = correctOceanMask(png.px, dayKtx);
    let differing = 0;
    for (let i = 0; i < again.length; i++)
        differing += again[i] !== png.px[i] ? 1 : 0;
    assert.equal(differing, 0, "bytes that the correction still changes; run tools/build-textures.sh");
});

// --- The correction on synthetic maps -------------------------------------------------------------

const OCEAN = [6, 13, 39], SHALLOW = [30, 70, 130], ICE = [250, 254, 255], LAVA = [30, 25, 18], BROWN_WATER = [90, 85, 60];
const SAND = [200, 180, 140], SALT = [245, 240, 230], GREEN_WATER = [60, 140, 60], OLIVE_WATER = [50, 52, 30], DARK_LAND = [70, 60, 50];

/** The BC1 block whose first texels, row by row, have one colour and the others another. */
function block(first, count = 16, other = first) {
    const px = Buffer.alloc(48);
    for (let i = 0; i < 16; i++)
        px.set(i < count ? first : other, 3 * i);
    return encodeBc1(px, 4, 4);
}

/** A day map of deep ocean with the given blocks { lat, lon, block } painted over the mask texels there. */
function dayMap(painted) {
    const blocks = Buffer.alloc(8192 * 6144 / 2, block(OCEAN));
    for (const p of painted)
        p.block.copy(blocks, texelAt(p.lat, p.lon) / 3 * 8);
    return ktx1(8192, 6144, GL_COMPRESSED_SRGB_S3TC_DXT1_EXT, GL_RGB, blocks);
}

for (const c of [
    { name: "ice in Antarctica becomes land", lat: -70, lon: 10, block: block(ICE), mask: 255, expected: 0 },
    { name: "dark land in Hawaii becomes land", lat: 19.6, lon: -155.5, block: block(LAVA), mask: 255, expected: 0 },
    { name: "deep ocean in Antarctica keeps its value", lat: -65, lon: 10, block: block(OCEAN), mask: 201, expected: 201 },
    { name: "shallow sea in Hawaii keeps its value", lat: 21, lon: -157.5, block: block(SHALLOW), mask: 255, expected: 255 },
    { name: "a texel half on land takes half", lat: -49.3, lon: 69.3, block: block(ICE, 8, OCEAN), mask: 255, expected: 128 },
    { name: "land over a water-coloured day map stays land", lat: -65, lon: 20, block: block(OCEAN), mask: 17, expected: 17 },
    { name: "a value below the share of water stays", lat: -65, lon: 30, block: block(ICE, 8, OCEAN), mask: 90, expected: 90 },
    { name: "brown water outside the regions keeps its value", lat: 1, lon: -49.6, block: block(BROWN_WATER), mask: 255, expected: 255 },
    { name: "a water-coloured texel south of 79° S becomes land", lat: -85, lon: -154, block: block(OCEAN), mask: 255, expected: 0 },
    { name: "ice at the ±180° meridian becomes land", lat: -78.5, lon: 179.95, block: block(ICE), mask: 255, expected: 0 },
    { name: "sand on the Aral Sea's bed becomes land", lat: 45, lon: 60.8, block: block(SAND), mask: 255, expected: 0 },
    { name: "salt in the Rann of Kutch becomes land", lat: 24.1, lon: 70.8, block: block(SALT), mask: 255, expected: 0 },
    { name: "green water in the Aral Sea keeps its value", lat: 45, lon: 59.7, block: block(GREEN_WATER), mask: 251, expected: 251 },
    { name: "a shore half sand, half green water takes half", lat: 45, lon: 59.3, block: block(SAND, 8, GREEN_WATER), mask: 255, expected: 128 },
    { name: "marsh in Lake Chad's northern pool becomes land", lat: 13.8, lon: 13.6, block: block([78, 81, 48]), mask: 255, expected: 0 },
    { name: "green water in Lake Chad's southern pool keeps its value", lat: 13.1, lon: 14.4, block: block([75, 81, 43]), mask: 255, expected: 255 },
    { name: "ice off North Greenland becomes land", lat: 82.4, lon: -46.2, block: block(ICE), mask: 255, expected: 0 },
    { name: "olive water off the Lena delta keeps its value", lat: 72.9, lon: 130, block: block(OLIVE_WATER), mask: 255, expected: 255 },
    { name: "dark land on the Lena delta keeps its value", lat: 72.5, lon: 126, block: block(DARK_LAND), mask: 180, expected: 180 },
    { name: "an island takes its share of a texel", lat: -19.07, lon: -169.89, block: block(LAVA, 12, OCEAN), mask: 255, expected: 64 },
    { name: "land in a texel beside an island's becomes land", lat: -19.25, lon: -170.07, block: block(LAVA), mask: 255, expected: 0 },
    { name: "land two texels from an island's keeps its value", lat: -19.42, lon: -169.89, block: block(LAVA), mask: 255, expected: 255 },
]) {
    test(`correction: ${c.name}`, () => {
        const rgb = Buffer.alloc(WIDTH * HEIGHT * 3, 255), o = texelAt(c.lat, c.lon);
        rgb.set([130, 121, c.mask], o);
        const day = dayMap([c]), corrected = correctOceanMask(rgb, day);
        assert.deepEqual([...corrected.subarray(o, o + 3)], [130, 121, c.expected]);
        assert.deepEqual([...rgb.subarray(o, o + 3)], [130, 121, c.mask], "the input is unchanged");
        assert.ok(correctOceanMask(corrected, day).equals(corrected), "a second pass changes nothing");
    });
}

test("correction: a file that is not the day map is refused", () => {
    const rgb = Buffer.alloc(WIDTH * HEIGHT * 3), day = dayMap([]);
    const patched = (offset, value) => {
        const file = Buffer.from(day);
        file.writeUInt32LE(value, offset);
        return file;
    };
    assert.throws(() => correctOceanMask(rgb, patched(0, 0)), /not a little-endian KTX 1\.1 file/);
    assert.throws(() => correctOceanMask(rgb, Buffer.alloc(10)), /not a little-endian KTX 1\.1 file/);
    assert.throws(() => correctOceanMask(rgb, patched(28, 0x83f0)), /format is 0x83f0/);
    assert.throws(() => correctOceanMask(rgb, patched(36, 4096)), /4096×6144 texels/);
    assert.throws(() => correctOceanMask(rgb, day.subarray(0, day.length - 8)), /bytes of blocks/);
});

test("correction: a relief and ocean map of another size is refused", () => {
    assert.throws(() => correctOceanMask(Buffer.alloc(WIDTH * HEIGHT * 3 - 3), dayMap([])), /expected 6291456/);
});
