// SPDX-License-Identifier: MIT
// Gate check: every file in the package's texture directory is credited.
//
//     node tools/check-credits.mjs <texture dir> CREDITS.md
//
// Lists every regular file under <texture dir> recursively and fails, naming each
// offender, when CREDITS.md does not contain `contents/textures/<relative path>`.
// Also fails when the directory is missing or holds no files.
import { readFileSync, readdirSync, statSync } from "node:fs";
import { join, relative, sep } from "node:path";

const [textureDir, creditsPath] = process.argv.slice(2);
if (!textureDir || !creditsPath) {
    console.error("usage: node tools/check-credits.mjs <texture dir> <CREDITS.md>");
    process.exit(2);
}

function fail(message) {
    console.error(`check-credits: FAIL: ${message}`);
    process.exit(1);
}

let isDir = false;
try {
    isDir = statSync(textureDir).isDirectory();
} catch {
    isDir = false;
}
if (!isDir) fail(`texture directory ${textureDir} does not exist`);

function listFiles(dir) {
    const files = [];
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
        const path = join(dir, entry.name);
        if (entry.isDirectory()) files.push(...listFiles(path));
        else if (entry.isFile()) files.push(path);
    }
    return files;
}

const files = listFiles(textureDir)
    .map((path) => relative(textureDir, path).split(sep).join("/"))
    .sort();
if (files.length === 0) fail(`texture directory ${textureDir} holds no files`);

const credits = readFileSync(creditsPath, "utf8");
const missing = files.filter((file) => !credits.includes(`contents/textures/${file}`));
if (missing.length > 0) {
    fail(`${creditsPath} does not name: ${missing.map((f) => `contents/textures/${f}`).join(", ")}`);
}
for (const file of files) console.log(`check-credits: contents/textures/${file} is credited`);
console.log(`check-credits: all ${files.length} texture files are named in ${creditsPath}`);
