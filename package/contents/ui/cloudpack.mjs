// SPDX-License-Identifier: MIT
//
// The cloud packer of Earth Live: rearranges the live cloud server's JPEG into a picture a quarter as
// high, without decoding a pixel, so that the map takes a quarter of the graphics memory.
//
// The server's map is grey, equirectangular and twice as wide as high, stored as a baseline JPEG with
// three components whose two colour components are empty. It holds data only within 67.5° of latitude:
// the eighth of its rows beyond either parallel is the mirror image of the rows below it, faded to one
// grey towards the pole. Qt stores a picture with four bytes per texel whatever its colours, so the
// packed picture keeps only the data rows and lays them out as three bands, the red, the green and the
// blue of one picture; neighbouring bands share 24 rows, which the texture filter needs at a band's
// edge. shaders/earth.frag reads the bands back, mirrors them and fades them (docs/renderer.md
// "Textures").
//
// A JPEG codes every block of 8 × 8 texels on its own, but for its average (the DC coefficient), which is
// coded as the difference from the block before. The blocks of a band keep their order, so all their bits
// are copied as they are; only the first difference of each band is written anew. The packed picture
// therefore decodes to exactly the texels of the whole one.
//
// The bytes come from the network: every read is checked, and a file of any other form is refused with a
// reason instead of being packed wrongly.
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "cloudpack.mjs" as CloudPack`. It reads no clock, does no I/O and uses no QML globals. Its long
// loops run in functions called once per run of bounded length, because Qt's JavaScript engine compiles a
// function only between two calls of it.

// --- The layout ---------------------------------------------------------------------------

const BLOCK = 8;                // texels along a block's side
const BANDS = 3;                // red, green, blue
// The smallest height with a block row between 67.5° and the start of the fade at 76.5° (MIRROR_PART).
const MIN_HEIGHT = 192;

/**
 * Where the packed picture of a cloud map of the given width holds the map's rows: rows, the rows of the
 * packed picture, which is as wide as the map; step, the rows from the start of a band to the start of the
 * next; first, the map's row that is row 0 of the red band. Band b holds the map's rows first + b · step …
 * first + b · step + rows − 1.
 */
export function cloudBands(width) {
    return { rows: width / 8 + 16, step: width / 8 - 8, first: width / 16 };
}

/** Whether a picture of this size is a packed cloud map. No map that is twice as wide as high has such a size. */
export function isPackedCloudMap(width, height) {
    return width >= 2 * MIN_HEIGHT && width % 128 === 0 && height === cloudBands(width).rows;
}

/**
 * Where a decoded picture of this size holds the rows of a cloud map: { rows, step, first } as cloudBands() gives them
 * for a packed picture at its own size, their halves for one decoded at half its width and height, whose bands share
 * 12 rows; null for a whole map.
 */
export function pictureBands(width, height) {
    if (isPackedCloudMap(width, height))
        return cloudBands(width);
    if (!isPackedCloudMap(2 * width, 2 * height))
        return null;
    const full = cloudBands(2 * width);
    return { rows: full.rows / 2, step: full.step / 2, first: full.first / 2 };
}

// --- Refusals ------------------------------------------------------------------------------

const NOT_JPEG = "not a JPEG file";
const BAD_HEADER = "the JPEG header is cut off or damaged";
const NOT_BASELINE = "not a baseline JPEG of 8 bits in one scan";
const SUBSAMPLED = "the JPEG's colour is subsampled";
const COLOURED = "the picture is coloured";
const BAD_COMPONENTS = "the JPEG has neither one nor three components";
const BAD_SIZE = "the picture is not twice as wide as high with a height that is a multiple of 64 of at least " + MIN_HEIGHT;
const RESTARTS = "the JPEG has restart intervals";
const WIDE_TABLE = "the JPEG has a 16-bit quantisation table";
const MISSING_TABLE = "the JPEG lacks a table";
const BAD_TABLE = "a code table of the JPEG is damaged";
const CUT_OFF = "the JPEG is cut off";
const BAD_DATA = "the JPEG's data are damaged";
const NOT_MIRRORED = "the rows beyond 67.5° are not the mirror image of the rows below";
const NO_CODE = "the JPEG's code table has no code for the first value of a band";

// --- The header ------------------------------------------------------------------------------

// The header up to the scan, for a file that can be packed, else { reason }: width, height, components
// ({ id, q, dc, ac }, the numbers of their tables), dqt and dht (the tables by number; the AC tables from
// 16 on), scan (the first byte of the scan's data).
function readHeader(b) {
    if (b.length < 2 || b[0] !== 0xff || b[1] !== 0xd8)
        return { reason: NOT_JPEG };
    const h = { width: 0, height: 0, components: [], dqt: {}, dht: {}, scan: 0 };
    let i = 2, plainColours = false;
    for (;;) {
        while (i + 1 < b.length && b[i] === 0xff && b[i + 1] === 0xff)
            i++;                                    // fill bytes before a marker
        if (i + 4 > b.length || b[i] !== 0xff)
            return { reason: BAD_HEADER };
        const marker = b[i + 1], from = i + 4, end = i + 2 + b[i + 2] * 256 + b[i + 3];
        if (marker < 0xc0 || (marker >= 0xd0 && marker <= 0xd9) || end < from || end > b.length)
            return { reason: BAD_HEADER };
        let reason = "";
        if (marker === 0xc4)
            reason = readCodeTables(b, from, end, h);
        else if (marker === 0xdb)
            reason = readQuantisation(b, from, end, h);
        else if (marker === 0xc0)
            reason = readFrame(b, from, end, h);
        else if (marker > 0xc0 && marker <= 0xcf)
            reason = NOT_BASELINE;
        else if (marker === 0xdd)
            reason = end - from !== 2 ? BAD_HEADER : b[from] !== 0 || b[from + 1] !== 0 ? RESTARTS : "";
        else if (marker === 0xee && end - from >= 12 && b[from] === 0x41 && b[from + 1] === 0x64)
            plainColours = b[from + 11] === 0;      // Adobe's marker, transform 0: red, green and blue
        else if (marker === 0xda)
            reason = readScan(b, from, end, h);
        if (reason !== "")
            return { reason: reason };
        i = end;
        if (marker === 0xda)
            break;
    }
    if (plainColours && h.components.length === 3)
        return { reason: COLOURED };
    h.scan = i;
    return h;
}

function readCodeTables(b, from, end, h) {
    while (from < end) {
        if (from + 17 > end || (b[from] & 0xef) > 3)
            return BAD_TABLE;
        const alternating = b[from] >= 16, counts = [], symbols = [];
        let total = 0, code = 0;
        for (let k = 1; k <= 16; k++) {
            const n = b[from + k];
            counts.push(n);
            total += n;
            code = 2 * code + n;                    // the first code that is free at this length
            if (code > (1 << k))
                return BAD_TABLE;
        }
        if (from + 17 + total > end)
            return BAD_TABLE;
        for (let k = 0; k < total; k++) {
            const s = b[from + 17 + k], size = s & 15;
            // DC: the size of a difference. AC: a run of zeros and the size of the value behind it.
            if (alternating ? size > 10 || (size === 0 && s !== 0 && s !== 0xf0) : s > 11)
                return BAD_TABLE;
            symbols.push(s);
        }
        h.dht[b[from]] = { counts: counts, symbols: symbols };
        from += 17 + total;
    }
    return "";
}

function readQuantisation(b, from, end, h) {
    while (from < end) {
        if (b[from] >= 16 && b[from] < 32)
            return WIDE_TABLE;
        if (b[from] > 3 || from + 65 > end)
            return BAD_HEADER;
        const values = [];
        for (let k = 1; k <= 64; k++)
            values.push(b[from + k]);
        h.dqt[b[from]] = values;
        from += 65;
    }
    return "";
}

function readFrame(b, from, end, h) {
    if (h.components.length > 0 || end - from < 6 || end - from !== 6 + 3 * b[from + 5])
        return BAD_HEADER;
    if (b[from] !== 8)
        return NOT_BASELINE;
    const n = b[from + 5];
    if (n !== 1 && n !== 3)
        return BAD_COMPONENTS;
    h.height = b[from + 1] * 256 + b[from + 2];
    h.width = b[from + 3] * 256 + b[from + 4];
    for (let k = 0; k < n; k++) {
        const at = from + 6 + 3 * k;
        // The sampling factors of a single component mean nothing.
        if (n === 3 && b[at + 1] !== 0x11)
            return SUBSAMPLED;
        h.components.push({ id: b[at], q: b[at + 2], dc: 0, ac: 0 });
    }
    if (h.width !== 2 * h.height || h.height % 64 !== 0 || h.height < MIN_HEIGHT)
        return BAD_SIZE;
    return "";
}

function readScan(b, from, end, h) {
    const n = h.components.length;
    if (n === 0 || end - from !== 4 + 2 * b[from])
        return BAD_HEADER;
    if (b[from] !== n)
        return NOT_BASELINE;
    for (let k = 0; k < n; k++) {
        const c = h.components[k], tables = b[from + 2 + 2 * k];
        if (b[from + 1 + 2 * k] !== c.id)
            return BAD_HEADER;
        c.dc = tables >> 4;
        c.ac = 16 + (tables & 15);
        if (h.dqt[c.q] === undefined || h.dht[c.dc] === undefined || h.dht[c.ac] === undefined)
            return MISSING_TABLE;
    }
    return b[end - 3] === 0 && b[end - 2] === 63 && b[end - 1] === 0 ? "" : NOT_BASELINE;
}

// --- Code tables ----------------------------------------------------------------------------------

// The codes of a table: { code, bits, symbol }.
function codesOf(table) {
    const out = [];
    let code = 0, k = 0;
    for (let bits = 1; bits <= 16; bits++) {
        for (let n = 0; n < table.counts[bits - 1]; n++)
            out.push({ code: code++, bits: bits, symbol: table.symbols[k++] });
        code *= 2;
    }
    return out;
}

function codeOf(codes, symbol) {
    for (let i = 0; i < codes.length; i++)
        if (codes[i].symbol === symbol)
            return codes[i];
    return null;
}

// For every 16 bits, the code they start with: its bits | its symbol << 8, or 0 for none.
function lookup(codes) {
    const out = new Int32Array(65536);
    for (let i = 0; i < codes.length; i++)
        fill(out, codes[i].code << (16 - codes[i].bits), 1 << (16 - codes[i].bits), codes[i].bits | (codes[i].symbol << 8));
    return out;
}

function fill(out, from, n, value) {
    for (let i = from; i < from + n; i++)
        out[i] = value;
}

// For every 16 bits, all AC codes with their values that lie in them completely: the bits they take |
// the coefficients they stand for << 8 | 65536 when the last one ends the block. 0 when not even the first
// one fits; at most 64 coefficients.
function chains(ac) {
    const out = new Int32Array(65536);
    for (let from = 0; from < 65536; from += 1024)
        chainRun(ac, out, from, from + 1024);
    return out;
}

function chainRun(ac, out, from, to) {
    for (let window = from; window < to; window++) {
        let bits = 0, n = 0, ended = 0;
        while (bits < 16) {
            const v = ac[(window << bits) & 0xffff], symbol = v >> 8, taken = (v & 255) + (symbol & 15);
            if (v === 0 || bits + taken > 16)
                break;
            if (symbol === 0) {
                bits += taken;
                ended = 65536;
                break;
            }
            if (n + (symbol >> 4) + 1 > 64)
                break;
            bits += taken;
            n += (symbol >> 4) + 1;
        }
        out[window] = bits | (n << 8) | ended;
    }
}

// --- The data ----------------------------------------------------------------------------------------

// The scan's data without the zero that follows every byte 255: { bits: their number, reason }.
function unstuff(input, from, out) {
    const s = { i: from, n: 0, marker: -1 };
    while (s.marker < 0 && s.i < input.length)
        unstuffRun(input, out, s, Math.min(input.length, s.i + 16384));
    if (s.marker < 0)
        return { bits: 0, reason: CUT_OFF };
    if (s.marker !== 0xd9)      // not the end of the picture
        return { bits: 0, reason: s.marker === 0xda || s.marker === 0xc4 ? NOT_BASELINE : BAD_DATA };
    return { bits: 8 * s.n, reason: "" };
}

function unstuffRun(input, out, s, end) {
    let i = s.i, n = s.n;
    while (i < end) {
        const v = input[i++];
        if (v !== 255) {
            out[n++] = v;
            continue;
        }
        while (i < input.length && input[i] === 255)
            i++;                                    // fill bytes before a marker
        if (i >= input.length)
            break;
        if (input[i] !== 0) {
            s.marker = input[i];
            break;
        }
        out[n++] = 255;
        i++;
    }
    s.i = i;
    s.n = n;
}

// The 16 bits from bit p on.
function peek(src, p) {
    const i = p >> 3;
    return (((src[i] << 16) | (src[i + 1] << 8) | src[i + 2]) >> (8 - (p & 7))) & 0xffff;
}

// The value of size bits that follows a DC code.
function valueOf(raw, size) {
    return raw < (1 << (size - 1)) ? raw - (1 << size) + 1 : raw;
}

// Follows the codes of one row of blocks from s.pos and s.dc on, to s.pos and s.dc. starts (from startAt on)
// takes the first bit of every brightness block, averages (from averageAt on) its DC value; an index below 0
// keeps nothing. t: the tables of tablesOf(). A fault goes to s.reason.
function walkRow(s, src, t, blocks, starts, startAt, averages, averageAt) {
    const dcTable = t.dc, acTable = t.ac, chain = t.chain, empty = t.empty, emptyBits = t.emptyBits;
    let pos = s.pos, dc = s.dc;
    for (let x = 0; x < blocks; x++) {
        if (startAt >= 0)
            starts[startAt + x] = pos;
        let i = pos >> 3;
        let v = dcTable[(((src[i] << 16) | (src[i + 1] << 8) | src[i + 2]) >> (8 - (pos & 7))) & 0xffff];
        if (v === 0) {
            s.reason = BAD_DATA;
            return;
        }
        pos += v & 255;
        const size = v >> 8;
        if (size > 0) {
            i = pos >> 3;
            const raw = ((((src[i] << 16) | (src[i + 1] << 8) | src[i + 2]) >> (8 - (pos & 7))) & 0xffff) >> (16 - size);
            dc += raw < (1 << (size - 1)) ? raw - (1 << size) + 1 : raw;
            pos += size;
        }
        if (averageAt >= 0)
            averages[averageAt + x] = dc;
        let k = 1;
        while (k < 64) {
            i = pos >> 3;
            const window = (((src[i] << 16) | (src[i + 1] << 8) | src[i + 2]) >> (8 - (pos & 7))) & 0xffff;
            v = chain[window];
            const behind = k + ((v >> 8) & 255);
            if (v !== 0 && behind < 64) {
                pos += v & 255;
                k = behind;
                if (v >= 65536)
                    break;
            } else {
                v = acTable[window];
                if (v === 0) {
                    s.reason = BAD_DATA;
                    return;
                }
                pos += (v & 255) + ((v >> 8) & 15);
                if ((v >> 8) === 0)
                    break;
                k += (v >> 12) + 1;
                if (k > 64) {
                    s.reason = BAD_DATA;
                    return;
                }
            }
        }
        for (let e = 0; e < emptyBits.length; e++) {
            i = pos >> 3;
            const bits = emptyBits[e];
            if ((((((src[i] << 16) | (src[i + 1] << 8) | src[i + 2]) >> (8 - (pos & 7))) & 0xffff) >> (16 - bits)) !== empty[e]) {
                s.reason = COLOURED;
                return;
            }
            pos += bits;
        }
    }
    if (pos > s.end) {
        s.reason = CUT_OFF;
        return;
    }
    s.pos = pos;
    s.dc = dc;
}

// The tables for walkRow(), or { reason }: dc, ac, chain (lookups of the brightness component), empty and
// emptyBits (the bits of the two empty colour blocks behind each brightness block, in words of at most 16),
// colourBits (their number).
function tablesOf(h) {
    const luma = h.components[0], ac = lookup(codesOf(h.dht[luma.ac]));
    const t = { dc: lookup(codesOf(h.dht[luma.dc])), ac: ac, chain: chains(ac), empty: [], emptyBits: [], colourBits: 0 };
    for (let k = 1; k < h.components.length; k++) {
        // An empty block: no difference of the average, end of the block.
        const words = [codeOf(codesOf(h.dht[h.components[k].dc]), 0), codeOf(codesOf(h.dht[h.components[k].ac]), 0)];
        for (let j = 0; j < 2; j++) {
            if (words[j] === null)
                return { reason: COLOURED };
            const last = t.emptyBits.length - 1;
            if (last >= 0 && t.emptyBits[last] + words[j].bits <= 16) {
                t.empty[last] = (t.empty[last] << words[j].bits) | words[j].code;
                t.emptyBits[last] += words[j].bits;
            } else {
                t.empty.push(words[j].code);
                t.emptyBits.push(words[j].bits);
            }
            t.colourBits += words[j].bits;
        }
    }
    return t;
}

// --- The mirror image -------------------------------------------------------------------------------

// The rows of blocks compared on either side of 67.5°: at most this many, and none beyond 76.5°, a 20th of
// the map's height further, where the fade begins.
const MIRROR_ROWS = 8;
const MIRROR_PART = 20;
// The averages of a block and of its mirror image may differ by one step of the JPEG's quantisation, because
// each is rounded to a whole step on its own, and by one of the 255 grey levels, because the texels were rounded
// before. A DC value is eight times the average, in steps.

function mirrorRows(blockRows) {
    return Math.min(MIRROR_ROWS, Math.floor(blockRows / MIRROR_PART));
}

function mirrorTolerance(quantStep) {
    return Math.max(1, Math.floor(8 / quantStep));
}

// Whether 2 · n rows of DC values are symmetric about their middle, in every block of the map's width.
function isMirrored(averages, from, blocks, n, tolerance) {
    for (let k = 0; k < n; k++)
        for (let x = 0; x < blocks; x++)
            if (Math.abs(averages[from + k * blocks + x] - averages[from + (2 * n - 1 - k) * blocks + x]) > tolerance)
                return false;
    return true;
}

// --- Writing ----------------------------------------------------------------------------------------------

// Appends the low n bits of v, n ≤ 16.
function put(w, v, n) {
    let acc = (w.acc << n) | v, bits = w.bits + n;
    while (bits >= 8) {
        bits -= 8;
        const byte = (acc >> bits) & 255;
        w.out[w.n++] = byte;
        if (byte === 255)
            w.out[w.n++] = 0;
    }
    w.acc = acc & ((1 << bits) - 1);
    w.bits = bits;
}

// Makes room for that many bits of data, each byte of which may need a zero behind it.
function reserve(w, bits) {
    const need = w.n + 2 * ((bits >> 3) + 4);
    if (need <= w.out.length)
        return;
    const larger = new Uint8Array(Math.max(need, Math.ceil(w.out.length * 1.25)));
    larger.set(w.out);
    w.out = larger;
}

// Appends the bits from … to − 1 of src.
function copy(w, src, from, to) {
    while (from < to) {
        const n = Math.min(16, to - from);
        put(w, peek(src, from) >> (16 - n), n);
        from += n;
    }
}

// Appends the blocks i … end − 1 of the three bands in turn, whose first blocks are a, b and c.
function copyRun(w, src, starts, a, b, c, i, end, colourBits) {
    const out = w.out;
    let n = w.n, acc = w.acc, bits = w.bits;
    for (; i < end; i++) {
        for (let k = 0; k < 3; k++) {
            const block = (k === 0 ? a : k === 1 ? b : c) + i, to = starts[block + 1] - colourBits;
            let p = starts[block];
            // Up to 16 bits at a time; acc holds fewer than 8 bits before them.
            while (p < to) {
                const m = to - p < 16 ? to - p : 16, q = p >> 3;
                acc = (acc << m) | ((((src[q] << 16) | (src[q + 1] << 8) | src[q + 2]) >> (8 - (p & 7))) & 0xffff) >> (16 - m);
                bits += m;
                p += m;
                while (bits >= 8) {
                    bits -= 8;
                    const byte = (acc >> bits) & 255;
                    out[n++] = byte;
                    if (byte === 255)
                        out[n++] = 0;
                }
                acc &= 255;
            }
        }
    }
    w.n = n;
    w.acc = acc & ((1 << bits) - 1);
    w.bits = bits;
}

// The header of the packed JPEG: red, green and blue (Adobe's marker with transform 0) with the brightness
// component's tables.
function packedHeader(h, width, height) {
    const luma = h.components[0];
    const out = [0xff, 0xd8,
        0xff, 0xee, 0, 14, 0x41, 0x64, 0x6f, 0x62, 0x65, 0, 100, 0, 0, 0, 0, 0,
        0xff, 0xdb, 0, 67, 0].concat(h.dqt[luma.q]);
    out.push(0xff, 0xc0, 0, 17, 8, height >> 8, height & 255, width >> 8, width & 255, 3, 82, 0x11, 0, 71, 0x11, 0, 66, 0x11, 0);
    const tables = [h.dht[luma.dc], h.dht[luma.ac]];
    for (let k = 0; k < 2; k++) {
        const length = 19 + tables[k].symbols.length;
        out.push(0xff, 0xc4, length >> 8, length & 255, 16 * k);
        for (let j = 0; j < 16; j++)
            out.push(tables[k].counts[j]);
        for (let j = 0; j < tables[k].symbols.length; j++)
            out.push(tables[k].symbols[j]);
    }
    out.push(0xff, 0xda, 0, 12, 3, 82, 0, 71, 0, 66, 0, 0, 63, 0);
    return out;
}

// --- Packing ------------------------------------------------------------------------------------------------

/**
 * Packs a cloud map. bytes: the server's JPEG file as a Uint8Array. Returns { bytes, width, height }, the packed
 * JPEG and its size (cloudBands()), or { reason }, a short English text, when the file cannot be packed: it is no
 * JPEG, not of the server's form, cut off or damaged, or its rows beyond 67.5° are not the mirror image that the
 * shader puts there. Throws for no input.
 */
export function packCloudMap(bytes) {
    if (!(bytes instanceof Uint8Array))
        return { reason: NOT_JPEG };
    const h = readHeader(bytes);
    if (h.reason !== undefined)
        return h;

    const src = new Uint8Array(bytes.length - h.scan + 8);      // zeros behind the end, for peek()
    const data = unstuff(bytes, h.scan, src);
    if (data.reason !== "")
        return { reason: data.reason };
    const blocks = h.width / BLOCK, blockRows = h.height / BLOCK;
    if (data.bits < 2 * blocks * blockRows)     // a block takes two bits or more: no large tables for a small file
        return { reason: CUT_OFF };
    const t = tablesOf(h);
    if (t.reason !== undefined)
        return { reason: t.reason };

    // Follow all codes: where the blocks of the data rows start, and the DC values around both parallels.
    const top = blockRows / 8, last = blockRows - top, n = mirrorRows(blockRows);
    const starts = new Int32Array(blocks * (last - top) + 1);
    const averages = new Int32Array(4 * n * blocks), rowStart = new Int32Array(blockRows);
    const s = { pos: 0, dc: 0, end: data.bits, reason: "" };
    for (let y = 0; y < blockRows; y++) {
        if (y === last)
            starts[blocks * (last - top)] = s.pos;
        rowStart[y] = s.dc;                     // the DC value of the block before the row
        const north = y - (top - n), south = y - (last - n);
        const kept = north >= 0 && north < 2 * n ? north : south >= 0 && south < 2 * n ? 2 * n + south : -1;
        walkRow(s, src, t, blocks, starts, y >= top && y < last ? (y - top) * blocks : -1, averages, kept < 0 ? -1 : kept * blocks);
        if (s.reason !== "")
            return { reason: s.reason };
    }
    if (s.end - s.pos >= 8)
        return { reason: BAD_DATA };
    const tolerance = mirrorTolerance(h.dqt[h.components[0].q][0]);
    if (!isMirrored(averages, 0, blocks, n, tolerance) || !isMirrored(averages, 2 * n * blocks, blocks, n, tolerance))
        return { reason: NOT_MIRRORED };

    const layout = cloudBands(h.width), rows = layout.rows / BLOCK, first = [];
    for (let k = 0; k < BANDS; k++)
        first.push(k * layout.step / BLOCK * blocks);           // each band's first block, from the first data row on
    const head = packedHeader(h, h.width, layout.rows);
    const w = { out: new Uint8Array(Math.ceil(bytes.length * 0.85) + 2048), n: 0, acc: 0, bits: 0 };
    w.out.set(head);
    w.n = head.length;

    // The first block of each band: its DC value itself, for no block is before it.
    const dcCodes = codesOf(h.dht[h.components[0].dc]);
    for (let k = 0; k < BANDS; k++) {
        const from = starts[first[k]], to = starts[first[k] + 1] - t.colourBits, v = t.dc[peek(src, from)];
        const bits = v & 255, size = v >> 8;
        const dc = rowStart[top + first[k] / blocks] + (size > 0 ? valueOf(peek(src, from + bits) >> (16 - size), size) : 0);
        let newSize = 0;
        while (Math.abs(dc) >= Math.pow(2, newSize))
            newSize++;
        const code = codeOf(dcCodes, newSize);
        if (code === null)
            return { reason: NO_CODE };
        reserve(w, 32 + to - from);
        put(w, code.code, code.bits);
        if (newSize > 0)
            put(w, dc < 0 ? dc + (1 << newSize) - 1 : dc, newSize);
        copy(w, src, from + bits + size, to);
    }
    for (let i = 1; i < blocks * rows; i += blocks) {
        const end = Math.min(blocks * rows, i + blocks);
        let bits = 0;
        for (let k = 0; k < BANDS; k++)
            bits += starts[first[k] + end] - starts[first[k] + i];
        reserve(w, bits);
        copyRun(w, src, starts, first[0], first[1], first[2], i, end, t.colourBits);
    }
    reserve(w, 32);
    if (w.bits > 0)
        put(w, (1 << (8 - w.bits)) - 1, 8 - w.bits);            // ones up to the next whole byte
    w.out[w.n++] = 0xff;
    w.out[w.n++] = 0xd9;
    return { bytes: w.out.slice(0, w.n), width: h.width, height: layout.rows };
}
