// SPDX-License-Identifier: MIT
// Gate check: every file in the package's asset directories is credited.
//
//     node tools/check-credits.mjs CREDITS.md <asset dir>...
//
// For each <asset dir> (for example build/package/contents/textures), lists every regular
// file under it recursively and fails, naming each offender, when CREDITS.md does not contain
// `contents/<basename of asset dir>/<relative path>`. Also fails when a directory is missing
// or holds no files.
import { readFileSync, readdirSync, statSync } from "node:fs";
import { basename, join, relative, sep } from "node:path";

const [creditsPath, ...assetDirs] = process.argv.slice(2);
if (!creditsPath || assetDirs.length === 0) {
    console.error("usage: node tools/check-credits.mjs <CREDITS.md> <asset dir>...");
    process.exit(2);
}

function fail(message) {
    console.error(`check-credits: FAIL: ${message}`);
    process.exit(1);
}

function listFiles(dir) {
    const files = [];
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
        const path = join(dir, entry.name);
        if (entry.isDirectory()) files.push(...listFiles(path));
        else if (entry.isFile()) files.push(path);
    }
    return files;
}

const credits = readFileSync(creditsPath, "utf8");
const missing = [];
let total = 0;
for (const dir of assetDirs) {
    let isDir = false;
    try {
        isDir = statSync(dir).isDirectory();
    } catch {
        isDir = false;
    }
    if (!isDir) fail(`asset directory ${dir} does not exist`);
    const prefix = `contents/${basename(dir)}/`;
    const files = listFiles(dir)
        .map((path) => prefix + relative(dir, path).split(sep).join("/"))
        .sort();
    if (files.length === 0) fail(`asset directory ${dir} holds no files`);
    for (const file of files) {
        if (credits.includes(file)) console.log(`check-credits: ${file} is credited`);
        else missing.push(file);
    }
    total += files.length;
}
if (missing.length > 0) fail(`${creditsPath} does not name: ${missing.join(", ")}`);
console.log(`check-credits: all ${total} asset files are named in ${creditsPath}`);
