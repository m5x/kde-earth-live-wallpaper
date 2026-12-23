#!/usr/bin/env node
// SPDX-License-Identifier: MIT
//
// Model of how many sparse city lights pass the shader's lights threshold at each level of the night
// map. Run it in the dev shell (ImageMagick decodes the uncompressed map) after
// tools/build-earth-maps.sh, which leaves that map in its cache:
//
//     nix develop --command node tools/night-lights-model.mjs [linear.png] [pyramid.ktx]
//
// linear.png defaults to .scratch/earth-maps/night-8k-linear.png, NASA's night map resized to
// 8192×4096 in linear light, 8 bits, before compression; pyramid.ktx defaults to the shipped
// package/contents/textures/night-linear.ktx. The output is a Markdown table (docs/renderer.md
// "Colour") with, per level 0–9 and model, the passing energy (thousands) and the passing count:
//
// - nl = dot(night, (0.3, 0.5, 0.2)) of a texel in linear light, as cityLights() in
//   shaders/earth.frag computes it;
// - passing energy = Σ nl · smoothstep(0.12, 0.45, nl) · 4^L over the level's texels, the light the
//   level shows, in units of a 4096×2048 map's texel area;
// - passing count = texels with nl > 0.12.
//
// Models:
// - uncompressed: linear.png and its levels, each the 2×2 average of the level above in linear light;
// - shipped pyramid: the levels as they decode from the BC1 file;
// - sRGB map, encoded average: the same map stored in sRGB, each level averaged on the encoded bytes and
//   the filtered value decoded, as Qt's mip chain and the shader would treat an ordinary sRGB picture.
//
// Bilinear and anisotropic filtering between texel centres and the mix of two levels are not modelled.

import { execFileSync } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { halve, pyramidLayout } from "./bc1.mjs";
import { decodeBc1, readKtxHeader } from "../tests/node/sky-files.mjs";

const WIDTH = 8192;
const HEIGHT = 4096;
const LAST = 9;
const T0 = 0.12;
const T1 = 0.45;

const linearPath = process.argv[2] ?? ".scratch/earth-maps/night-8k-linear.png";
const pyramidPath = process.argv[3] ?? "package/contents/textures/night-linear.ktx";

const decode = (c) => (c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4));
const encode = (l) => (l <= 0.0031308 ? l * 12.92 : 1.055 * Math.pow(l, 1 / 2.4) - 0.055);
const smoothstep = (a, b, x) => {
    const t = Math.min(Math.max((x - a) / (b - a), 0), 1);
    return t * t * (3 - 2 * t);
};

const raw = (v) => v / 255;
const srgbLut = Float64Array.from({ length: 256 }, (_, i) => decode(i / 255));
const srgb = (v) => srgbLut[v];

// Energy and count of level L, whose RGB texels fill the rectangle r of a picture of the given width;
// light maps a stored value (0..255) to linear light.
function measure(px, width, r, L, light) {
    let energy = 0, count = 0;
    for (let y = r.y; y < r.y + r.h; y++) {
        for (let i = (y * width + r.x) * 3, end = i + r.w * 3; i < end; i += 3) {
            const nl = 0.3 * light(px[i]) + 0.5 * light(px[i + 1]) + 0.2 * light(px[i + 2]);
            if (nl > T0) {
                energy += nl * smoothstep(T0, T1, nl);
                count++;
            }
        }
    }
    return { energy: energy * 4 ** (L - 1) / 1000, count };
}

// The rows of a map and its chain of 2×2 averages of the stored bytes.
function measureChain(level0, light) {
    const rows = [];
    let px = level0;
    for (let L = 0, w = WIDTH, h = HEIGHT; L <= LAST; L++, w /= 2, h /= 2) {
        rows.push(measure(px, w, { x: 0, y: 0, w, h }, L, light));
        if (L < LAST)
            px = halve(px, w, h, false);
    }
    return rows;
}

if (!existsSync(linearPath))
    throw new Error(`${linearPath} not found; run tools/build-earth-maps.sh or pass a path`);
const linear = execFileSync("magick", [linearPath, "-depth", "8", "rgb:-"], { maxBuffer: 1 << 28 });
if (linear.length !== WIDTH * HEIGHT * 3)
    throw new Error(`${linearPath}: expected ${WIDTH}×${HEIGHT} RGB, got ${linear.length} bytes`);

const file = readFileSync(pyramidPath), header = readKtxHeader(file), layout = pyramidLayout(WIDTH, LAST);
if (header === null || header.pixelWidth !== layout.w || header.pixelHeight !== layout.h)
    throw new Error(`${pyramidPath}: not a KTX 1.1 pyramid of ${layout.w}×${layout.h}`);
const pyramid = decodeBc1(file.subarray(header.dataOffset), layout.w, layout.h);

const encodedByte = Uint8Array.from({ length: 256 }, (_, i) => Math.round(255 * encode(i / 255)));
const encoded = Buffer.from(linear.map((v) => encodedByte[v]));

const models = [
    { name: "uncompressed", rows: measureChain(linear, raw) },
    { name: `shipped pyramid (\`${pyramidPath.split("/").pop()}\`)`, rows: layout.rects.map((r, L) => measure(pyramid, layout.w, r, L, raw)) },
    { name: "sRGB map, levels averaged on encoded bytes", rows: measureChain(encoded, srgb) },
];

const levels = models[0].rows.map((_, L) => L);
const table = (title, rows) => {
    console.log(`${title}\n\n| Model | ${levels.map((L) => `L${L} (${WIDTH >> L})`).join(" | ")} |\n|---|${levels.map(() => "---").join("|")}|`);
    for (const [name, cells] of rows)
        console.log(`| ${name} | ${cells.join(" | ")} |`);
};
table("Passing energy (thousands) / passing count per level:",
    models.map((m) => [m.name, m.rows.map((r) => `${r.energy.toFixed(2)} / ${r.count}`)]));
console.log();
table("Energy against the uncompressed map:",
    models.slice(1).map((m) => [m.name, m.rows.map((r, L) => {
        const reference = models[0].rows[L].energy;
        return reference > 0 ? `${(100 * (r.energy / reference - 1)).toFixed(1)} %` : "—";
    })]));
