// SPDX-License-Identifier: MIT
// Checks of the built shaders (tools/build.sh), one test for each source under shaders/: no array or matrix
// in a shader's own memory is read or written with a computed index. Such a variable cannot stay in
// registers, and AMD's drivers then hold scratch memory for every wave the card can run at once
// (docs/renderer.md "Shader variants").
//
// Read is the SPIR-V inside each .qsb, for a vertex shader in its standard and its batchable form: every
// access chain that starts at a global (storage class Private) or a local variable or parameter (Function).
// Uniforms, samplers, inputs and outputs may be indexed, and so may the components of a single vector.
import { test } from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, readdirSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const SOURCES = fileURLToPath(new URL("../../shaders/", import.meta.url));
const BUILT = fileURLToPath(new URL("../../build/package/contents/shaders/", import.meta.url));

// Numbers of the SPIR-V specification: section 3 and the instructions' layouts.
const MAGIC = 0x07230203, HEADER_WORDS = 5;
const OP_TYPE_FIRST = 19, OP_TYPE_LAST = 39, OP_TYPE_VECTOR = 23, OP_TYPE_STRUCT = 30;
const OP_CONSTANT = 43, OP_FUNCTION_PARAMETER = 55, OP_VARIABLE = 59;
const OP_ACCESS_CHAIN = 65, OP_IN_BOUNDS_ACCESS_CHAIN = 66;
const STORAGE_CLASSES = { 6: "global", 7: "local" };

/** The SPIR-V module of a .qsb file as 32-bit words. */
function spirv(qsb, batchable) {
    const directory = mkdtempSync(join(tmpdir(), "earthlive-spirv-"));
    try {
        const file = join(directory, "module.spv");
        execFileSync("qsb", [...(batchable ? ["-b"] : []), "-x", "spirv.100", "-o", file, qsb], { stdio: "pipe" });
        const bytes = readFileSync(file);
        const words = new Uint32Array(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
        assert.equal(words[0], MAGIC, `${qsb} holds no SPIR-V`);
        return words;
    } finally {
        rmSync(directory, { recursive: true });
    }
}

/** The computed indices into arrays and matrices of a module's global and local variables, as texts. */
function computedIndices(words) {
    const types = new Map();      // id → { op, operands }
    const constants = new Map();  // id → value
    const pointers = new Map();   // id → { type, variable } of variables, parameters and access chains
    const found = [];
    for (let at = HEADER_WORDS; at < words.length;) {
        const op = words[at] & 0xffff, count = words[at] >>> 16;
        assert.ok(count > 0, "a SPIR-V instruction has no length");
        const a = words.subarray(at + 1, at + count);
        if (op >= OP_TYPE_FIRST && op <= OP_TYPE_LAST) {
            types.set(a[0], { op: op, operands: a.subarray(1) });
        } else if (op === OP_CONSTANT) {
            constants.set(a[1], a[2]);
        } else if (op === OP_VARIABLE || op === OP_FUNCTION_PARAMETER) {
            pointers.set(a[1], { type: a[0], variable: a[1] });
        } else if (op === OP_ACCESS_CHAIN || op === OP_IN_BOUNDS_ACCESS_CHAIN) {
            const base = pointers.get(a[2]);
            pointers.set(a[1], { type: a[0], variable: base.variable });
            const [storage, pointee] = types.get(base.type).operands;
            let type = types.get(pointee);
            a.subarray(3).forEach((index, place) => {
                if (storage in STORAGE_CLASSES && type.op !== OP_TYPE_VECTOR && !constants.has(index))
                    found.push(`${STORAGE_CLASSES[storage]} variable %${base.variable}, index ${place + 1}`);
                type = types.get(type.operands[type.op === OP_TYPE_STRUCT ? constants.get(index) : 0]);
            });
        }
        at += count;
    }
    return found;
}

const sources = readdirSync(SOURCES).filter((name) => /\.(frag|vert)$/.test(name)).sort();

test("the package has shaders", () => {
    assert.notEqual(sources.length, 0, "no shader sources under shaders/, which tools/build.sh compiles");
});

for (const name of sources) {
    test(`${name} indexes no array of its own with a computed index`, () => {
        const qsb = join(BUILT, name + ".qsb");
        assert.ok(existsSync(qsb), `${qsb} is missing: run tools/build.sh first`);
        const found = [];
        for (const batchable of name.endsWith(".vert") ? [false, true] : [false])
            for (const text of computedIndices(spirv(qsb, batchable)))
                found.push(`${batchable ? "batchable" : "standard"} form: ${text}`);
        assert.deepEqual(found, [], `${name}: AMD's drivers need scratch memory for this`);
    });
}
