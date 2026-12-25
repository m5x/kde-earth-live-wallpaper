// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/cloudpack.mjs on generated 1024 × 512 maps in the live cloud server's form
// (cloud-map-fixtures.mjs), encoded and decoded by ImageMagick: the packed picture holds exactly the texels of
// the whole map in every form that is accepted, every other form and every damaged file is refused with its
// reason, and no input makes the packer throw.
import { test } from "node:test";
import assert from "node:assert/strict";

import { packCloudMap, cloudBands, isPackedCloudMap, pictureBands } from "../../package/contents/ui/cloudpack.mjs";
import { blocks, decoded, FORMS, greyMap, jpeg, waves } from "./cloud-map-fixtures.mjs";

const W = 1024, H = 512;
const WAVES = greyMap(waves, W);
const FILE = jpeg(WAVES, W, H, FORMS.colour);

// The segments of a JPEG's header: { marker, from (its 0xFF), end }.
function segments(b) {
    const out = [];
    for (let i = 2; ;) {
        const end = i + 2 + b[i + 2] * 256 + b[i + 3];
        out.push({ marker: b[i + 1], from: i, end });
        if (b[i + 1] === 0xda)
            return out;
        i = end;
    }
}

function codeTables(b) {
    return segments(b).filter(s => s.marker === 0xc4).map(s => Buffer.from(b.slice(s.from, s.end)).toString("hex")).join();
}

// A copy of FILE with the bytes from … end − 1 replaced.
function spliced(from, end, bytes) {
    return Uint8Array.from([...FILE.slice(0, from), ...bytes, ...FILE.slice(end)]);
}

function refused(bytes, reason, message) {
    const r = packCloudMap(bytes);
    assert.deepEqual(Object.keys(r), ["reason"], message + ": " + JSON.stringify(Object.keys(r)));
    assert.match(r.reason, reason, message);
}

// --- The layout -----------------------------------------------------------------------------

test("the bands hold the rows within 67.5° and share 24 rows", () => {
    const expected = { 1024: [144, 120, 64], 2048: [272, 248, 128], 4096: [528, 504, 256], 8192: [1040, 1016, 512] };
    for (const [width, [rows, step, first]] of Object.entries(expected)) {
        assert.deepEqual(cloudBands(Number(width)), { rows, step, first });
        assert.equal(rows - step, 24);
        assert.equal(first + 2 * step + rows, width / 2 - first, "the last band ends at 67.5° south");
    }
});

test("a packed picture is told from a whole map by its size", () => {
    for (const w of [1024, 2048, 4096, 8192]) {
        assert.equal(isPackedCloudMap(w, cloudBands(w).rows), true, w + " packed");
        assert.equal(isPackedCloudMap(w, w / 2), false, w + " whole");
    }
    for (const [w, h] of [[0, 0], [1, 1], [64, 32], [64, 24], [1024, 143], [NaN, NaN]])
        assert.equal(isPackedCloudMap(w, h), false, w + "x" + h);
});

test("the bands of a decoded picture: a packed one at its own size and at half of it, none in a whole map", () => {
    for (const w of [1024, 2048, 4096, 8192]) {
        const full = cloudBands(w);
        assert.deepEqual(pictureBands(w, full.rows), full);
        assert.deepEqual(pictureBands(w / 2, full.rows / 2), { rows: full.rows / 2, step: full.step / 2, first: full.first / 2 });
        assert.equal(pictureBands(w, w / 2), null);
    }
    assert.deepEqual(pictureBands(4096, 520), { rows: 520, step: 508, first: 256 });
    for (const [w, h] of [[1, 1], [64, 32], [4096, 519], [NaN, NaN]])
        assert.equal(pictureBands(w, h), null, w + "x" + h);
});

// --- Packing ----------------------------------------------------------------------------------

for (const [mapName, grey] of [["waves", WAVES], ["blocks", greyMap(blocks, W)]]) {
    for (const form of Object.keys(FORMS)) {
        test(`the ${mapName} map in the form ${form} is packed texel for texel`, () => {
            const whole = jpeg(grey, W, H, FORMS[form]);
            assert.equal(whole[segments(whole).find(s => s.marker === 0xc0).from + 9], form === "grey" ? 1 : 3, "components");
            const kept = whole.slice();
            const packed = packCloudMap(whole);
            assert.equal(packed.reason, undefined);
            assert.deepEqual([packed.width, packed.height], [1024, 144]);
            assert.equal(packed.bytes instanceof Uint8Array && packed.bytes.length === packed.bytes.buffer.byteLength, true);
            assert.equal(Buffer.compare(whole, kept), 0, "the input is left as it is");
            const a = decoded(whole), b = decoded(packed.bytes), { rows, step, first } = cloudBands(W);
            assert.equal(b.length, W * 144 * 3, "the size of the decoded picture");
            let different = 0;
            for (let band = 0; band < 3; band++)
                for (let y = 0; y < rows; y++)
                    for (let x = 0; x < W; x++)
                        if (b[3 * (y * W + x) + band] !== a[3 * ((first + band * step + y) * W + x)])
                            different++;
            assert.equal(different, 0);
            // The rows that two neighbouring bands share.
            for (let y = step; y < rows; y++)
                for (let x = 0; x < W; x++)
                    for (let band = 0; band < 2; band++)
                        assert.equal(b[3 * (y * W + x) + band], b[3 * ((y - step) * W + x) + band + 1]);
        });
    }
}

test("the form with its own code tables has other tables than the standard ones", () => {
    assert.notEqual(codeTables(jpeg(WAVES, W, H, FORMS.ownTables)), codeTables(FILE));
});

// --- Refusals -----------------------------------------------------------------------------------

test("what is no JPEG file is refused", () => {
    for (const input of [new Uint8Array(0), new Uint8Array(4000), Uint8Array.of(0xff), Uint8Array.from("<html>", c => c.charCodeAt(0)),
        undefined, null, "", 7, {}])
        refused(input, /not a JPEG/, String(input).slice(0, 20));
});

test("a file cut off anywhere is refused", () => {
    const scan = segments(FILE).at(-1).end;
    for (const length of [2, 3, 5, 100, 400, scan - 1])
        refused(FILE.slice(0, length), /header is cut off/, "the first " + length + " bytes");
    // A map that differs only in its last rows has the same bytes up to them.
    const other = Buffer.from(WAVES);
    other.fill(0, W * (H - H / 8));
    const otherFile = jpeg(other, W, H, FORMS.colour);
    const behindData = FILE.findIndex((v, i) => v !== otherFile[i]);
    assert.equal(behindData > scan && behindData < FILE.length - 1000, true);
    for (const [length, where] of [[scan, "no data"], [scan + 1000, "at the start"], [FILE.length >> 1, "in the middle"],
        [behindData + 100, "behind the last data row"], [FILE.length - 2, "before the end marker"], [FILE.length - 1, "within the end marker"]]) {
        refused(FILE.slice(0, length), /^the JPEG is cut off/, where);
        // The same with an end marker put behind it.
        if (length < FILE.length - 2 && FILE[length - 1] !== 255)
            refused(Uint8Array.from([...FILE.slice(0, length), 0xff, 0xd9]), /cut off|damaged/, where + ", with an end marker");
    }
});

test("other codings, colours and sizes are refused", () => {
    const magick = (...args) => jpeg(WAVES, W, H, args);
    refused(magick("-type", "TrueColor", "-sampling-factor", "1x1", "-interlace", "JPEG"), /baseline/, "progressive");
    refused(magick("-type", "TrueColor", "-sampling-factor", "4:2:0"), /subsampled/, "4:2:0");
    refused(magick("-type", "TrueColor", "-sampling-factor", "4:2:2"), /subsampled/, "4:2:2");
    refused(magick("-colorspace", "CMYK"), /neither one nor three components/, "four components");
    refused(jpeg(WAVES.subarray(0, W * 448), W, 448, FORMS.colour), /twice as wide as high/, "1024 × 448");
    refused(jpeg(greyMap(waves, 1040), 1040, 520, FORMS.colour), /multiple of 64/, "1040 × 520");
    refused(jpeg(greyMap(waves, 256), 256, 128, FORMS.colour), /at least/, "256 × 128");
    const rgb = Buffer.alloc(3 * W * H);
    WAVES.forEach((v, i) => rgb.fill(v, 3 * i, 3 * i + 3));
    for (let x = 500; x < 520; x++)
        rgb[3 * (300 * W + x)] ^= 0x60;
    refused(jpeg(rgb, W, H, FORMS.colour, 3), /coloured/, "a red stroke");
});

test("rows beyond 67.5° that are no mirror image are refused", () => {
    const plain = Buffer.alloc(W * H);
    for (let i = 0; i < plain.length; i++)
        plain[i] = Math.max(0, Math.min(255, Math.round(waves(i % W, Math.floor(i / W), W, H))));
    refused(jpeg(plain, W, H, FORMS.colour), /mirror image/, "nowhere mirrored");
    for (const [name, from] of [["north", 0], ["south", H - H / 8]]) {
        const part = Buffer.from(WAVES);
        for (let y = from; y < from + H / 8; y++)
            for (let x = 400; x < 464; x++)
                part[y * W + x] = 255 - part[y * W + x];
        refused(jpeg(part, W, H, FORMS.colour), /mirror image/, "not mirrored in 64 columns, " + name);
    }
});

test("restart intervals and tables that are missing, damaged or too wide are refused", () => {
    const all = segments(FILE), scan = all.at(-1), codes = all.filter(s => s.marker === 0xc4), quant = all.find(s => s.marker === 0xdb);
    refused(spliced(scan.from, scan.from, [0xff, 0xdd, 0, 4, 0, 16]), /restart/, "restart intervals");
    assert.equal(packCloudMap(spliced(scan.from, scan.from, [0xff, 0xdd, 0, 4, 0, 0])).reason, undefined, "an interval of 0 is none");
    refused(spliced(codes[0].from, codes[0].end, []), /lacks a table/, "no first code table");
    refused(spliced(quant.from, quant.end, []), /lacks a table/, "no quantisation table");
    refused(spliced(quant.from, quant.end, [0xff, 0xdb, 0, 131, 0x10, ...new Array(128).fill(1)]), /16-bit/, "a 16-bit table");
    refused(spliced(codes[0].from + 5, codes[0].from + 6, [3]), /table of the JPEG is damaged/, "more codes than there are");
    refused(spliced(codes[0].end - 1, codes[0].end, [200]), /table of the JPEG is damaged/, "a difference of 200 bits");
});

test("damaged data are refused", () => {
    const at = segments(FILE).at(-1).end;
    refused(spliced(at + 5000, at + 5002, [0xff, 0xd0]), /data are damaged/, "a restart marker within the data");
    refused(spliced(FILE.length - 2, FILE.length - 2, [1, 2, 3, 4]), /data are damaged/, "bytes behind the last block");
});

test("a code table without a code for a band's first value is refused", () => {
    // The first block of the file is bright; from there the map falls evenly to black within 40 rows. At quality
    // 100 black itself needs a code for a larger value than every difference in the file, and its own table lacks it.
    const falling = Buffer.alloc(W * H);
    for (let y = 0; y < H; y++)
        falling.fill(Math.max(0, 232 - 6 * Math.min(y, H - 1 - y)), y * W, (y + 1) * W);
    refused(jpeg(falling, W, H, FORMS.ownTables), /no code for the first value/, "black data rows");
    assert.equal(packCloudMap(jpeg(falling, W, H, FORMS.colour)).reason, undefined, "the standard table has the code");
});

test("no damage makes the packer throw", () => {
    let seed = 20261224;
    const random = n => {
        seed = (Math.imul(seed, 1103515245) + 12345) >>> 0;
        return Math.floor(seed / 4294967296 * n);
    };
    const header = segments(FILE).at(-1).end, sources = [FILE, jpeg(WAVES, W, H, FORMS.ownTables), jpeg(WAVES, W, H, FORMS.grey)];
    for (let k = 0; k < 200; k++) {
        const bytes = sources[k % 3].slice();
        // Every second file is changed in its header.
        for (let i = 1 + random(8); i > 0; i--)
            bytes[2 + random(k % 2 === 0 ? header : bytes.length - 2)] = random(256);
        const r = packCloudMap(bytes);
        assert.equal(typeof r.reason === "string" && r.reason.length > 0 || r.bytes instanceof Uint8Array && r.height === 144, true, "file " + k);
    }
});
