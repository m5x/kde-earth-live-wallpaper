#!/usr/bin/env node
// SPDX-License-Identifier: MIT
//
// Model of how many sparse city lights pass the shader's lights threshold at each mip
// level of the night map, for the ways the map can be stored and filtered. Run it in the
// dev shell (ImageMagick decodes the images) after tools/build-textures.sh has fetched the
// upstream source:
//
//     nix develop --command node tools/night-lights-model.mjs [source.jpg] [linear.png]
//
// source.jpg defaults to .scratch/textures/src/night.jpg (upstream's sRGB night map at the
// pinned commit, fetched by tools/build-textures.sh); linear.png defaults to the shipped
// package/contents/textures/night-linear.png, whose row is printed only when the file
// exists. The output is a Markdown table (docs/renderer.md "Colour") with, per mip level
// 0–6 and model, the passing energy (thousands) and the passing count:
//
// - nl = dot(night, (0.3, 0.5, 0.2)) of a texel in linear light, as cityLights() in
//   shaders/earth.frag computes it;
// - passing energy = Σ nl · smoothstep(0.12, 0.45, nl) · 4^L over the level's texels (the
//   light the level shows, scaled to level 0's texel area);
// - passing count = texels with nl > 0.12.
//
// Models:
// - upstream: the source as an sRGB8 texture (WebGL decodes before filtering); each level
//   is the 2×2 average of the previous level in linear light (exact piecewise sRGB curve),
//   stored again as sRGB8;
// - sRGB map, encoded average: the source sampled as plain RGBA8 (Qt Quick); each level
//   averages the encoded bytes, and the shader decodes the filtered value;
// - linear map: linear.png, sampled raw; each level averages the stored (linear) bytes;
// - pre-thresholded linear map: each texel's exact linear colour times
//   smoothstep(0.12, 0.45, nl), stored as 8-bit linear and averaged per level, with no
//   threshold in the shader (energy = Σ nl · 4^L, no passing count).
//
// Assumptions: every level is a 2×2 box filter of the previous one, rounded to the nearest
// 8-bit value; drivers' mip generation may differ by one step per level. Bilinear and
// anisotropic filtering between texel centres are not modelled.

import { execFileSync } from "node:child_process";
import { existsSync } from "node:fs";

const WIDTH = 4096;
const HEIGHT = 2048;
const LEVELS = 7;
const T0 = 0.12;
const T1 = 0.45;

const sourcePath = process.argv[2] ?? ".scratch/textures/src/night.jpg";
const linearPath = process.argv[3] ?? "package/contents/textures/night-linear.png";

function decodeImage(path) {
    if (!existsSync(path))
        throw new Error(`${path} not found; run tools/build-textures.sh or pass a path`);
    const raw = execFileSync("magick", [path, "-depth", "8", "rgb:-"], { maxBuffer: 1 << 28 });
    if (raw.length !== WIDTH * HEIGHT * 3)
        throw new Error(`${path}: expected ${WIDTH}×${HEIGHT} RGB, got ${raw.length} bytes`);
    return new Uint8Array(raw.buffer, raw.byteOffset, raw.length);
}

const decode = (c) => (c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4));
const encode = (l) => {
    l = Math.min(Math.max(l, 0), 1);
    return l <= 0.0031308 ? l * 12.92 : 1.055 * Math.pow(l, 1 / 2.4) - 0.055;
};
const smoothstep = (a, b, x) => {
    const t = Math.min(Math.max((x - a) / (b - a), 0), 1);
    return t * t * (3 - 2 * t);
};
const toByte = (v) => Math.round(Math.min(Math.max(v, 0), 1) * 255);

const srgbLut = Float64Array.from({ length: 256 }, (_, i) => decode(i / 255));
const rawLut = Float64Array.from({ length: 256 }, (_, i) => i / 255);

// The next level of an RGB byte image: 2×2 box, averaged after mapping each byte through
// lut, stored through store (a function of the average returning a byte).
function downsample(level, width, height, lut, store) {
    const w = width >> 1;
    const h = height >> 1;
    const out = new Uint8Array(w * h * 3);
    for (let y = 0; y < h; y++) {
        const r0 = 2 * y * width * 3;
        const r1 = r0 + width * 3;
        for (let x = 0; x < w; x++) {
            for (let c = 0; c < 3; c++) {
                const i = 6 * x + c;
                const sum = lut[level[r0 + i]] + lut[level[r0 + i + 3]] + lut[level[r1 + i]] + lut[level[r1 + i + 3]];
                out[(y * w + x) * 3 + c] = store(sum / 4);
            }
        }
    }
    return out;
}

// Energy and count per level. lut maps a stored byte to linear light; mipLut and mipStore
// build the chain; thresholded false sums nl without the shader threshold.
function measure(level0, lut, mipLut, mipStore, thresholded = true) {
    const rows = [];
    let level = level0;
    let width = WIDTH;
    let height = HEIGHT;
    for (let L = 0; L < LEVELS; L++) {
        let energy = 0;
        let count = 0;
        for (let i = 0; i < width * height; i++) {
            const nl = 0.3 * lut[level[3 * i]] + 0.5 * lut[level[3 * i + 1]] + 0.2 * lut[level[3 * i + 2]];
            energy += thresholded ? nl * smoothstep(T0, T1, nl) : nl;
            if (nl > T0)
                count++;
        }
        rows.push({ energy: energy * 4 ** L / 1000, count: thresholded ? count : null });
        if (L + 1 < LEVELS) {
            level = downsample(level, width, height, mipLut, mipStore);
            width >>= 1;
            height >>= 1;
        }
    }
    return rows;
}

const source = decodeImage(sourcePath);
const models = [];
models.push({
    name: "upstream (sRGB8 texture, mip chain averaged in linear light)",
    rows: measure(source, srgbLut, srgbLut, (l) => toByte(encode(l))),
});
models.push({
    name: "sRGB map, mip chain averaged on encoded bytes",
    rows: measure(source, srgbLut, rawLut, toByte),
});
if (existsSync(linearPath)) {
    models.push({
        name: `linear map (${linearPath.split("/").pop()}), sampled raw`,
        rows: measure(decodeImage(linearPath), rawLut, rawLut, toByte),
    });
}
const preThresholded = new Uint8Array(source.length);
for (let i = 0; i < WIDTH * HEIGHT; i++) {
    const r = srgbLut[source[3 * i]], g = srgbLut[source[3 * i + 1]], b = srgbLut[source[3 * i + 2]];
    const k = smoothstep(T0, T1, 0.3 * r + 0.5 * g + 0.2 * b);
    preThresholded[3 * i] = toByte(r * k);
    preThresholded[3 * i + 1] = toByte(g * k);
    preThresholded[3 * i + 2] = toByte(b * k);
}
models.push({
    name: "pre-thresholded linear map (no shader threshold)",
    rows: measure(preThresholded, rawLut, rawLut, toByte, false),
});

const levels = Array.from({ length: LEVELS }, (_, L) => L);
const header = `| Model | ${levels.map((L) => `L${L}`).join(" | ")} |`;
const rule = `|---|${levels.map(() => "---").join("|")}|`;
console.log("Passing energy (thousands) / passing count per mip level:\n");
console.log(header);
console.log(rule);
for (const m of models) {
    const cells = m.rows.map((r) => (r.count === null ? r.energy.toFixed(2) : `${r.energy.toFixed(2)} / ${r.count}`));
    console.log(`| ${m.name} | ${cells.join(" | ")} |`);
}

const up = models[0].rows;
console.log("\nRelative to upstream (energy % / count difference):\n");
console.log(header);
console.log(rule);
for (const m of models.slice(1)) {
    const cells = m.rows.map((r, L) => {
        const e = up[L].energy > 0 ? `${((100 * r.energy) / up[L].energy).toFixed(1)} %` : "—";
        return r.count === null ? e : `${e} / ${r.count - up[L].count >= 0 ? "+" : ""}${r.count - up[L].count}`;
    });
    console.log(`| ${m.name} | ${cells.join(" | ")} |`);
}
