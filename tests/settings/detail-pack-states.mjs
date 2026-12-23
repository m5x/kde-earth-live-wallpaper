// SPDX-License-Identifier: MIT
// Writes the data directories of tests/settings/tst_detailpack.qml, one per state of an installed detail pack:
// - complete/: the 36 files;
// - incomplete/: 35 of them;
// - other-format/: the 36 files in contents/tiles-2/;
// - unreadable/: the 36 files; the test gives the page an answer that they cannot be listed;
// - removed/: the 36 files, and in removed/system/, a second data directory, 35 of them; the test has the loopback
//   server delete removed/kpackage/ and then removed/system/.
// The settings page reads only names, so each tile is an empty file; the metadata is the pack's own.
//
// Usage: node tests/settings/detail-pack-states.mjs <out-dir>
import { copyFileSync, mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { PACK_ID, TILES_FOLDER, folderFiles } from "../../package/contents/ui/detail.mjs";

const outDir = process.argv[2];
if (!outDir) {
    console.error("usage: node tests/settings/detail-pack-states.mjs <out-dir>");
    process.exit(2);
}

function writePack(dataDir, tilesFolder, files) {
    const pack = join(outDir, dataDir, "kpackage", "generic", PACK_ID);
    mkdirSync(join(pack, tilesFolder), { recursive: true });
    copyFileSync(new URL("../../tools/detail-pack/metadata.json", import.meta.url), join(pack, "metadata.json"));
    for (const file of files)
        writeFileSync(join(pack, tilesFolder, file), "");
}

const all = folderFiles();
writePack("complete", TILES_FOLDER, all);
writePack("incomplete", TILES_FOLDER, all.slice(1));
writePack("other-format", "contents/tiles-2", all);
writePack("unreadable", TILES_FOLDER, all);
writePack("removed", TILES_FOLDER, all);
writePack("removed/system", TILES_FOLDER, all.slice(1));
