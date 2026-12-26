// SPDX-License-Identifier: MIT
// Readers for the shipped night-sky files, written for the tests independently of the
// encoders in tools/sky/: a PNG reader (chunk list, CRC check, inflate, all five row
// filters), the 24-bit texel decoders, decoders for BC1 (DXT1) and BC3 (DXT5) blocks, a KTX 1.1 header reader,
// upstream's stars.bin reader and the inverse of the proper-motion propagation; and the decoder of the
// space station's mesh (contents/textures/iss-model.png), independent of tools/build-iss-model.mjs.
import zlib from "node:zlib";

const SIGNATURE = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];

function crc32(bytes) {
    let c = ~0;
    for (const b of bytes) {
        c ^= b;
        for (let k = 0; k < 8; k++)
            c = (c >>> 1) ^ (0xedb88320 & -(c & 1));
    }
    return ~c >>> 0;
}

/**
 * Reads an 8-bit RGB PNG: { w, h, bitDepth, colourType, interlace, chunks (types in file
 * order), px (w·h·3 bytes) }. Throws on a bad signature, a bad CRC, or a format other than
 * 8-bit RGB without interlace.
 */
export function readPng(buf) {
    SIGNATURE.forEach((b, i) => {
        if (buf[i] !== b)
            throw new Error("not a PNG");
    });
    const chunks = [], idat = [];
    let ihdr = null;
    for (let o = 8; o < buf.length;) {
        const length = buf.readUInt32BE(o), type = buf.toString("latin1", o + 4, o + 8);
        const data = buf.subarray(o + 8, o + 8 + length);
        if (crc32(buf.subarray(o + 4, o + 8 + length)) !== buf.readUInt32BE(o + 8 + length))
            throw new Error(`bad CRC in ${type}`);
        chunks.push(type);
        if (type === "IHDR")
            ihdr = data;
        else if (type === "IDAT")
            idat.push(data);
        o += 12 + length;
    }
    const w = ihdr.readUInt32BE(0), h = ihdr.readUInt32BE(4);
    const bitDepth = ihdr[8], colourType = ihdr[9], interlace = ihdr[12];
    const result = { w, h, bitDepth, colourType, interlace, chunks, px: null };
    if (bitDepth !== 8 || colourType !== 2 || interlace !== 0)
        return result;
    const raw = zlib.inflateSync(Buffer.concat(idat)), stride = w * 3, px = new Uint8Array(stride * h);
    for (let y = 0; y < h; y++) {
        const filter = raw[y * (stride + 1)], line = raw.subarray(y * (stride + 1) + 1, (y + 1) * (stride + 1));
        for (let x = 0; x < stride; x++) {
            const a = x >= 3 ? px[y * stride + x - 3] : 0;
            const b = y > 0 ? px[(y - 1) * stride + x] : 0;
            const c = x >= 3 && y > 0 ? px[(y - 1) * stride + x - 3] : 0;
            let pred;
            if (filter === 0) pred = 0;
            else if (filter === 1) pred = a;
            else if (filter === 2) pred = b;
            else if (filter === 3) pred = (a + b) >> 1;
            else if (filter === 4) {
                const p = a + b - c, pa = Math.abs(p - a), pb = Math.abs(p - b), pc = Math.abs(p - c);
                pred = pa <= pb && pa <= pc ? a : pb <= pc ? b : c;
            } else throw new Error(`row filter ${filter}`);
            px[y * stride + x] = (line[x] + pred) & 255;
        }
    }
    result.px = px;
    return result;
}

/** The 24-bit value of the RGB texel at byte offset o (R = high byte). */
export function texel24(px, o) {
    return px[o] * 65536 + px[o + 1] * 256 + px[o + 2];
}

/** RA in degrees of a 24-bit RA texel value. */
export const raOf = (v) => v / 16777216 * 360;
/** Dec in degrees of a 24-bit Dec texel value. */
export const decOf = (v) => v / 16777215 * 180 - 90;

/** Upstream's stars.bin: 4 little-endian float32 per star (RA, Dec, V, B−V). */
export function readStarsBin(buf) {
    const stars = [];
    for (let o = 0; o + 16 <= buf.length; o += 16)
        stars.push({ ra: buf.readFloatLE(o), dec: buf.readFloatLE(o + 4), mag: buf.readFloatLE(o + 8), bv: buf.readFloatLE(o + 12) });
    return stars;
}

/** The fields of a KTX 1.1 header and the first image size: null when the identifier differs. */
export function readKtxHeader(buf) {
    const id = [0xab, 0x4b, 0x54, 0x58, 0x20, 0x31, 0x31, 0xbb, 0x0d, 0x0a, 0x1a, 0x0a];
    if (!id.every((b, i) => buf[i] === b))
        return null;
    const u = (i) => buf.readUInt32LE(12 + 4 * i);
    return {
        endianness: u(0), glType: u(1), glTypeSize: u(2), glFormat: u(3), glInternalFormat: u(4),
        glBaseInternalFormat: u(5), pixelWidth: u(6), pixelHeight: u(7), pixelDepth: u(8),
        numberOfArrayElements: u(9), numberOfFaces: u(10), numberOfMipmapLevels: u(11),
        bytesOfKeyValueData: u(12), imageSize: buf.readUInt32LE(64 + u(12)), dataOffset: 68 + u(12),
    };
}

function rgb565(c) {
    return [((c >> 11) & 31) * 255 / 31, ((c >> 5) & 63) * 255 / 63, (c & 31) * 255 / 31];
}

/**
 * Decodes BC1 blocks (8 bytes per 4×4 block, rows of blocks from the top) into w·h·3 float
 * RGB values in 0..255, with the four-colour and the three-colour-plus-black modes.
 */
export function decodeBc1(data, w, h) {
    const out = new Float32Array(w * h * 3);
    let o = 0;
    for (let by = 0; by < h; by += 4) {
        for (let bx = 0; bx < w; bx += 4) {
            const c0 = data[o] | (data[o + 1] << 8), c1 = data[o + 2] | (data[o + 3] << 8);
            const bits = (data[o + 4] | (data[o + 5] << 8) | (data[o + 6] << 16) | (data[o + 7] << 24)) >>> 0;
            const p0 = rgb565(c0), p1 = rgb565(c1);
            const palette = c0 > c1
                ? [p0, p1, p0.map((v, i) => (2 * v + p1[i]) / 3), p0.map((v, i) => (v + 2 * p1[i]) / 3)]
                : [p0, p1, p0.map((v, i) => (v + p1[i]) / 2), [0, 0, 0]];
            for (let k = 0; k < 16; k++) {
                const colour = palette[(bits >>> (2 * k)) & 3];
                const x = bx + (k & 3), y = by + (k >> 2);
                out.set(colour, (y * w + x) * 3);
            }
            o += 8;
        }
    }
    return out;
}

/** The RGB values (0..255) of the texel at x, y of BC1 blocks for a w-wide image. */
export function bc1Texel(data, w, x, y) {
    const o = ((y >> 2) * (w >> 2) + (x >> 2)) * 8;
    return decodeBc1(data.subarray(o, o + 8), 4, 4).subarray(((y & 3) * 4 + (x & 3)) * 3, ((y & 3) * 4 + (x & 3)) * 3 + 3);
}

/**
 * Decodes BC4 blocks, the alpha blocks of BC3 (8 bytes per 4×4 block, rows of blocks from the top), into w·h
 * float values in 0..255. stride is the distance of two blocks in bytes: 16 inside BC3, 8 alone.
 */
export function decodeAlpha(data, w, h, stride) {
    const out = new Float32Array(w * h);
    for (let block = 0; block < w * h / 16; block++) {
        const bytes = data.subarray(block * stride, block * stride + 8), [a0, a1] = bytes;
        const values = a0 > a1
            ? [a0, a1, (6 * a0 + a1) / 7, (5 * a0 + 2 * a1) / 7, (4 * a0 + 3 * a1) / 7, (3 * a0 + 4 * a1) / 7, (2 * a0 + 5 * a1) / 7, (a0 + 6 * a1) / 7]
            : [a0, a1, (4 * a0 + a1) / 5, (3 * a0 + 2 * a1) / 5, (2 * a0 + 3 * a1) / 5, (a0 + 4 * a1) / 5, 0, 255];
        const left = block % (w / 4) * 4, top = Math.floor(block / (w / 4)) * 4;
        for (let texel = 0; texel < 16; texel++) {
            let index = 0;
            for (let b = 0; b < 3; b++) {
                const bit = 16 + 3 * texel + b;
                index |= ((bytes[bit >> 3] >> (bit & 7)) & 1) << b;
            }
            out[(top + (texel >> 2)) * w + left + (texel & 3)] = values[index];
        }
    }
    return out;
}

/** The RGB and alpha values (0..255) of the texel at x, y of BC3 blocks for a w-wide image: [r, g, b, a]. */
export function bc3Texel(data, w, x, y) {
    const o = ((y >> 2) * (w >> 2) + (x >> 2)) * 16, k = (y & 3) * 4 + (x & 3);
    const p0 = rgb565(data[o + 8] | (data[o + 9] << 8)), p1 = rgb565(data[o + 10] | (data[o + 11] << 8));
    // BC3 has the four-colour mode only, whichever end is larger.
    const share = [1, 0, 2 / 3, 1 / 3][(data[o + 12 + (k >> 2)] >> (2 * (k & 3))) & 3];
    return [...p0.map((v, c) => v * share + p1[c] * (1 - share)), decodeAlpha(data.subarray(o, o + 8), 4, 4, 8)[k]];
}

const DEG = Math.PI / 180;
const MAS = DEG / 3600000;

function unit(ra, dec) {
    const a = ra * DEG, d = dec * DEG;
    return [Math.cos(d) * Math.cos(a), Math.cos(d) * Math.sin(a), Math.sin(d)];
}

/** Angular separation in degrees of two (RA, Dec) positions in degrees. */
export function separation(ra1, dec1, ra2, dec2) {
    const a = unit(ra1, dec1), b = unit(ra2, dec2);
    const cross = Math.hypot(a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]);
    return Math.atan2(cross, a[0] * b[0] + a[1] * b[1] + a[2] * b[2]) / DEG;
}

/**
 * The position `years` before the given one for a star with proper motion (pmRA projected,
 * pmDE; milliarcseconds per year), as the inverse of moving a star along its local east and
 * north directions and renormalising: the fixed point of p = normalise(s·p' − t·v(p)), where
 * v(p) is the motion vector at p, t = years and s = |p + t·v(p)| = sqrt(1 + (t·|pm|)²).
 * Iterated until a step changes p by less than 1e-12 rad. Returns { ra in [0, 360), dec }.
 */
export function unpropagate(ra, dec, pmRAmas, pmDEmas, years) {
    const target = unit(ra, dec);
    const ma = pmRAmas * MAS * years, md = pmDEmas * MAS * years, s = Math.sqrt(1 + ma * ma + md * md);
    let p = target.slice();
    for (let i = 0; i < 100; i++) {
        const rxy = Math.hypot(p[0], p[1]);
        const cosA = rxy > 0 ? p[0] / rxy : 1, sinA = rxy > 0 ? p[1] / rxy : 0, sinD = p[2], cosD = rxy;
        const east = [-sinA, cosA, 0], north = [-sinD * cosA, -sinD * sinA, cosD];
        const q = [0, 1, 2].map((k) => s * target[k] - (ma * east[k] + md * north[k]));
        const n = Math.hypot(q[0], q[1], q[2]);
        const next = q.map((v) => v / n);
        const step = Math.hypot(next[0] - p[0], next[1] - p[1], next[2] - p[2]);
        p = next;
        if (step < 1e-12)
            break;
    }
    let outRa = Math.atan2(p[1], p[0]) / DEG;
    if (outRa < 0)
        outRa += 360;
    return { ra: outRa % 360, dec: Math.atan2(p[2], Math.hypot(p[0], p[1])) / DEG };
}

/**
 * The triangles of the station's mesh: readPng() of iss-model.png as contents/data/iss-model.mjs (model)
 * describes it, [{ joint, p, normal, colour }], p and normal three { x, y, z } (metres, unit vectors of
 * the model frame), colour three [r, g, b] (sRGB bytes).
 */
export function decodeIssModel(png, model) {
    const triangles = [], range = model.COORDINATE_RANGE;
    for (let i = 0; i < model.TRIANGLES; i++) {
        const first = (Math.floor(i / model.TRIANGLES_PER_ROW) * png.w + (i % model.TRIANGLES_PER_ROW) * 12) * 3;
        const t = { joint: png.px[first + 8] / 20, p: [], normal: [], colour: [] };
        for (let k = 0; k < 3; k++) {
            const b = png.px.subarray(first + k * 12, first + k * 12 + 12);
            const metres = (o) => (b[o] * 256 + b[o + 1]) / 65535 * 2 * range - range;
            t.p.push({ x: metres(0), y: metres(2), z: metres(4) });
            let x = b[6] / 255 * 2 - 1, y = b[7] / 255 * 2 - 1;
            const z = 1 - Math.abs(x) - Math.abs(y);
            if (z < 0)
                [x, y] = [(1 - Math.abs(y)) * (x < 0 ? -1 : 1), (1 - Math.abs(x)) * (y < 0 ? -1 : 1)];
            const l = Math.hypot(x, y, z);
            t.normal.push({ x: x / l, y: y / l, z: z / l });
            if (b[8] !== png.px[first + 8])
                throw new Error("the corners of triangle " + i + " hang on two joints");
            t.colour.push([b[9], b[10], b[11]]);
        }
        triangles.push(t);
    }
    return triangles;
}
