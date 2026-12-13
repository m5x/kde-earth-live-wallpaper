// SPDX-License-Identifier: MIT
// Validates package/metadata.json for the Earth Live wallpaper.
// Usage: node tools/check-metadata.mjs [path/to/metadata.json]
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const file =
  process.argv[2] ?? fileURLToPath(new URL("../package/metadata.json", import.meta.url));

let metadata;
try {
  metadata = JSON.parse(readFileSync(file, "utf8"));
} catch (error) {
  console.error(`check-metadata: cannot read ${file} as JSON: ${error.message}`);
  process.exit(1);
}

const failures = [];
const plugin = metadata?.KPlugin ?? {};
const isNonEmptyString = (value) => typeof value === "string" && value.trim() !== "";

const expectEqual = (label, actual, expected) => {
  if (actual !== expected) {
    failures.push(`${label} is ${JSON.stringify(actual)}, expected ${JSON.stringify(expected)}`);
  }
};

expectEqual("KPackageStructure", metadata?.KPackageStructure, "Plasma/Wallpaper");
expectEqual("KPlugin.Id", plugin.Id, "io.github.m5x.earthlive");
expectEqual("KPlugin.Name", plugin.Name, "Earth Live");
expectEqual("KPlugin.License", plugin.License, "MIT");

if (
  !Array.isArray(plugin.Authors) ||
  plugin.Authors.length === 0 ||
  !plugin.Authors.every((author) => isNonEmptyString(author?.Name))
) {
  failures.push("KPlugin.Authors must be a non-empty list of entries with a Name");
}
for (const key of ["Version", "Description", "Category", "Copyright"]) {
  if (!isNonEmptyString(plugin[key])) {
    failures.push(`KPlugin.${key} must be a non-empty string`);
  }
}
// The project's website and bug-report address.
for (const key of ["Website", "BugReportUrl"]) {
  let url = null;
  try {
    url = new URL(plugin[key]);
  } catch {
    // reported below
  }
  if (url === null || url.protocol !== "https:") {
    failures.push(`KPlugin.${key} must be an https: URL, got ${JSON.stringify(plugin[key])}`);
  }
}
if (!isNonEmptyString(metadata?.["X-Plasma-API-Minimum-Version"])) {
  failures.push("X-Plasma-API-Minimum-Version must be a non-empty string");
}

if (failures.length > 0) {
  for (const failure of failures) {
    console.error(`check-metadata: ${failure}`);
  }
  process.exit(1);
}
console.log(`check-metadata: ${file} is valid (${plugin.Id} ${plugin.Version})`);
