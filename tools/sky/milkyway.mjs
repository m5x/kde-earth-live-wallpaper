// SPDX-License-Identifier: MIT
// Derivation of the Milky Way map (package/contents/textures/milkyway.ktx): Earth Now's Milky
// Way shader (web/index.html: band in galactic coordinates + wide map + tint, sRGB decode,
// noise floor, centre damping) evaluated from its three textures and baked into one
// equirectangular RGB map, 4096×2048 with 2×2 supersampling in linear light, normalised by its
// maximum (MILKY_WAY_SCALE, which the renderer multiplies back), sRGB-encoded to 8 bits and
// compressed to BC1 (DXT1) in a KTX 1.1 file with one mip level.
//
// Map convention (the sky's, not three.js's): u = RA / 360° (RA grows to the right),
// v = 0.5 − Dec / 180° (north at the top, the first data row is Dec +90°).
//
// ImageMagick (magick) only decodes the JPEGs to raw bytes (decodeJpeg); everything else is
// pure. See docs/development.md "Night-sky data".
import { execFileSync } from "node:child_process";

export const MILKY_WAY_WIDTH = 4096;
export const MILKY_WAY_HEIGHT = 2048;
export const MILKY_WAY_SUPERSAMPLING = 2;
export const GL_COMPRESSED_RGB_S3TC_DXT1_EXT = 0x83f0;
export const GL_RGB = 0x1907;

// Equatorial (J2000) → galactic rotation, as upstream's shader.
const M = [
    [-0.0548755604, -0.8734370902, -0.4838350155],
    [0.4941094279, -0.4448296300, 0.7469822445],
    [-0.8676661490, -0.1980763734, 0.4559837762],
];

/** A JPEG's pixels as { w, h, c, px } with c = 1 (grey) or 3 (RGB) bytes per pixel. */
export function decodeJpeg(file, channels) {
    const dims = execFileSync("magick", ["identify", "-format", "%w %h", file]).toString().split(" ").map(Number);
    const px = execFileSync("magick", [file, "-depth", "8", channels === 1 ? "gray:-" : "rgb:-"], { maxBuffer: 1 << 28 });
    if (px.length !== dims[0] * dims[1] * channels)
        throw new Error(`${file}: ${px.length} bytes for ${dims[0]}x${dims[1]}x${channels}`);
    return { w: dims[0], h: dims[1], c: channels, px };
}

// Bilinear sample of channel ch at u, v in [0, 1] (top-left origin, texel centres at
// (i + 0.5) / w); u wraps or clamps, v clamps.
function bilinear(img, u, v, ch, wrapU) {
    const x = u * img.w - 0.5, y = Math.min(Math.max(v * img.h - 0.5, 0), img.h - 1);
    const x0 = Math.floor(x), y0 = Math.floor(y), fx = x - x0, fy = y - y0;
    const X = (i) => (wrapU ? ((i % img.w) + img.w) % img.w : Math.min(Math.max(i, 0), img.w - 1));
    const Y = (j) => Math.min(Math.max(j, 0), img.h - 1);
    const at = (i, j) => img.px[(Y(j) * img.w + X(i)) * img.c + ch] / 255;
    return (at(x0, y0) * (1 - fx) + at(x0 + 1, y0) * fx) * (1 - fy)
        + (at(x0, y0 + 1) * (1 - fx) + at(x0 + 1, y0 + 1) * fx) * fy;
}

const srgbDecode = (c) => (c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4));
const srgbEncode = (c) => (c <= 0.0031308 ? 12.92 * c : 1.055 * Math.pow(c, 1 / 2.4) - 0.055);
const smooth = (a, b, x) => {
    const t = Math.min(1, Math.max(0, (x - a) / (b - a)));
    return t * t * (3 - 2 * t);
};

/**
 * Upstream's Milky Way colour (linear RGB, before its strength factor) at equatorial RA, Dec
 * in radians. srcs = { band, wide, tint } as decodeJpeg returns them for milkyway.jpg,
 * milkyway-wide.jpg and milkyway-tint.jpg.
 */
export function upstreamColour(srcs, ra, de) {
    const e = [Math.cos(de) * Math.cos(ra), Math.cos(de) * Math.sin(ra), Math.sin(de)];
    const g = M.map((r) => r[0] * e[0] + r[1] * e[1] + r[2] * e[2]);
    const bDeg = Math.asin(Math.max(-1, Math.min(1, g[2]))) * 180 / Math.PI;
    const gu = [Math.atan2(g[1], g[0]) / (2 * Math.PI) + 0.5, (bDeg + 52) / 75.9375];
    const inBand = smooth(0, 0.013, gu[1]) * (1 - smooth(0.987, 1, gu[1]));
    // three.js flips image rows: texture v = 1 is the image's top row.
    const uvx = (((0.5 - ra / (2 * Math.PI)) % 1) + 1) % 1, uvy = 0.5 + de / Math.PI;
    const wide = bilinear(srcs.wide, uvx, 1 - uvy, 0, true);
    const band = gu[1] >= 0 && gu[1] <= 1 ? bilinear(srcs.band, gu[0], 1 - gu[1], 0, true) : 0;
    const tint = [0, 1, 2].map((ch) => bilinear(srcs.tint, uvx, 1 - uvy, ch, true));
    let c = tint.map((k) => (wide + (band - wide) * inBand) * k);
    c = c.map(srgbDecode).map((x) => Math.pow(Math.max(x - 0.2, 0) / 0.8, 1.5));
    const warm = smooth(0, 0.2588, g[0] / Math.max(Math.hypot(g[0], g[1]), 1e-4));
    const m = Math.max(...c);
    const f = (1 - warm) * Math.pow(1 + Math.pow(m / 0.095, 4), -0.25) + warm * (0.1294 / (m + 0.3));
    return c.map((x) => x * f);
}

/** The W × H linear RGB map (Float32Array, rows from the top) with ss × ss samples per texel. */
export function bake(srcs, W, H, ss) {
    const lin = new Float32Array(W * H * 3);
    for (let y = 0; y < H; y++) {
        for (let x = 0; x < W; x++) {
            let r = 0, g = 0, b = 0;
            for (let sy = 0; sy < ss; sy++) {
                for (let sx = 0; sx < ss; sx++) {
                    const u = (x + (sx + 0.5) / ss) / W, v = (y + (sy + 0.5) / ss) / H;
                    const c = upstreamColour(srcs, u * 2 * Math.PI, (0.5 - v) * Math.PI);
                    r += c[0]; g += c[1]; b += c[2];
                }
            }
            const o = (y * W + x) * 3;
            lin[o] = r / (ss * ss);
            lin[o + 1] = g / (ss * ss);
            lin[o + 2] = b / (ss * ss);
        }
    }
    return lin;
}

/** The largest value of a linear map. */
export function maximum(lin) {
    let max = 0;
    for (const x of lin)
        max = Math.max(max, x);
    return max;
}

/** A linear map divided by scale, sRGB-encoded to 8 bits. */
export function to8(lin, scale) {
    const px = new Uint8Array(lin.length);
    for (let i = 0; i < lin.length; i++)
        px[i] = Math.round(srgbEncode(Math.min(1, lin[i] / scale)) * 255);
    return px;
}

const to565 = (r, g, b) => (Math.round(r * 31 / 255) << 11) | (Math.round(g * 63 / 255) << 5) | Math.round(b * 31 / 255);
const from565 = (c) => [((c >> 11) & 31) * 255 / 31, ((c >> 5) & 63) * 255 / 63, (c & 31) * 255 / 31];

/**
 * BC1 blocks of an 8-bit RGB image (W, H multiples of 4): per 4×4 block the per-channel
 * maximum and minimum as the endpoints c0 ≥ c1 (four-colour mode; one colour when equal), each
 * texel the nearest of the four palette colours. 8 bytes per block, blocks row by row.
 */
export function encodeBc1(px, W, H) {
    const out = Buffer.alloc((W / 4) * (H / 4) * 8);
    let o = 0;
    for (let by = 0; by < H; by += 4) {
        for (let bx = 0; bx < W; bx += 4) {
            const block = [];
            for (let y = 0; y < 4; y++) {
                for (let x = 0; x < 4; x++) {
                    const i = ((by + y) * W + bx + x) * 3;
                    block.push([px[i], px[i + 1], px[i + 2]]);
                }
            }
            const lo = [0, 1, 2].map((c) => Math.min(...block.map((p) => p[c])));
            const hi = [0, 1, 2].map((c) => Math.max(...block.map((p) => p[c])));
            let c0 = to565(...hi), c1 = to565(...lo);
            if (c0 < c1)
                [c0, c1] = [c1, c0];
            let idx = 0;
            if (c0 !== c1) {
                const p0 = from565(c0), p1 = from565(c1);
                const pal = [p0, p1, p0.map((v, i) => (2 * v + p1[i]) / 3), p0.map((v, i) => (v + 2 * p1[i]) / 3)];
                block.forEach((p, k) => {
                    let best = 0, bestDistance = Infinity;
                    pal.forEach((q, j) => {
                        const d = (p[0] - q[0]) ** 2 + (p[1] - q[1]) ** 2 + (p[2] - q[2]) ** 2;
                        if (d < bestDistance) {
                            bestDistance = d;
                            best = j;
                        }
                    });
                    idx |= best << (2 * k);
                });
            }
            out.writeUInt16LE(c0, o);
            out.writeUInt16LE(c1, o + 2);
            out.writeUInt32LE(idx >>> 0, o + 4);
            o += 8;
        }
    }
    return out;
}

/**
 * A KTX 1.1 file of one compressed 2D image with one mip level: the 64-byte header
 * (glType 0, glTypeSize 1, glFormat 0, no key/value data), imageSize, then the data.
 */
export function ktx1(W, H, glInternalFormat, glBaseInternalFormat, data) {
    const h = Buffer.alloc(64 + 4);
    Buffer.from([0xab, 0x4b, 0x54, 0x58, 0x20, 0x31, 0x31, 0xbb, 0x0d, 0x0a, 0x1a, 0x0a]).copy(h, 0);
    const fields = [0x04030201, 0, 1, 0, glInternalFormat, glBaseInternalFormat, W, H, 0, 0, 1, 1, 0];
    fields.forEach((x, i) => h.writeUInt32LE(x >>> 0, 12 + 4 * i));
    h.writeUInt32LE(data.length, 64);
    return Buffer.concat([h, data]);
}

/** The shipped map from the decoded sources: { ktx (file bytes), scale (linear maximum) }. */
export function milkyWay(srcs) {
    const lin = bake(srcs, MILKY_WAY_WIDTH, MILKY_WAY_HEIGHT, MILKY_WAY_SUPERSAMPLING);
    const scale = maximum(lin);
    const px = to8(lin, scale);
    const ktx = ktx1(MILKY_WAY_WIDTH, MILKY_WAY_HEIGHT, GL_COMPRESSED_RGB_S3TC_DXT1_EXT, GL_RGB,
        encodeBc1(px, MILKY_WAY_WIDTH, MILKY_WAY_HEIGHT));
    return { ktx, scale };
}
