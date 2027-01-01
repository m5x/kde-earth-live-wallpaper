// SPDX-License-Identifier: MIT
// Checks of tools/measure.sh against fixture /proc and /sys trees and stub nvidia-smi and
// journalctl commands: every missing source prints "n/a" without failing, and the table
// shows the values a fixture implies. The fixture formats follow the kernel's
// documentation of /proc/<pid>/stat, smaps_rollup, DRM fdinfo (drm-usage-stats) and the
// amdgpu sysfs files, and nvidia-smi's documented output (docs/measurement.md). They test
// the parsing and the n/a paths, not real hardware. Everything is written below
// build/scratch/measure-test/.
import { test } from "node:test";
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync, symlinkSync, chmodSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const script = path.join(repo, "tools/measure.sh");
const scratch = path.join(repo, "build/scratch/measure-test");

// A bin directory with only the tools the script needs (no nvidia-smi, no journalctl).
function toolDir(dir) {
    mkdirSync(dir, { recursive: true });
    for (const tool of ["bash", "awk", "cat", "date", "getconf", "sleep", "sort", "basename", "dirname"]) {
        const found = spawnSync("bash", ["-c", `command -v ${tool}`], { encoding: "utf8" }).stdout.trim();
        if (found)
            symlinkSync(found, path.join(dir, tool));
        else
            assert.notEqual(tool, "bash", "bash is required");
    }
    return dir;
}

function clockTicks() {
    const out = spawnSync("bash", ["-c", "getconf CLK_TCK"], { encoding: "utf8" }).stdout.trim();
    return /^[1-9][0-9]*$/.test(out) ? Number(out) : 100;
}

function run(args, env) {
    return new Promise((resolve) => {
        const child = spawn(path.join(env.TOOLS, "bash"), [script, ...args], {
            env: { PATH: env.PATH, EARTHLIVE_MEASURE_PROC: env.PROC, EARTHLIVE_MEASURE_SYS: env.SYS, HOME: scratch },
        });
        let stdout = "", stderr = "";
        child.stdout.on("data", (d) => (stdout += d));
        child.stderr.on("data", (d) => (stderr += d));
        child.on("close", (code) => resolve({ code, stdout, stderr }));
    });
}

// Rows of the Markdown table as { metric: { value, source } }.
function table(stdout) {
    const rows = {};
    for (const line of stdout.split("\n")) {
        const m = /^\| (.+?) \| (.+?) \| (.+?) \|$/.exec(line);
        if (m && m[1] !== "metric" && m[1] !== "---")
            rows[m[1]] = { value: m[2], source: m[3] };
    }
    return rows;
}

function write(file, content, mode) {
    mkdirSync(path.dirname(file), { recursive: true });
    writeFileSync(file, content);
    if (mode)
        chmodSync(file, mode);
}

// /proc/<pid>/stat with the given utime and stime (fields 14 and 15); the command name
// contains a space and a parenthesis, as the kernel allows.
function statLine(pid, comm, utime, stime) {
    const after = ["S", 1, pid, pid, 0, -1, 4194560, 100, 0, 0, 0, utime, stime, 0, 0, 20, 0, 12, 0, 1000];
    return `${pid} (${comm}) ${after.join(" ")}\n`;
}

test("every source missing: exit 0 and every metric n/a", async () => {
    const root = path.join(scratch, "empty");
    rmSync(root, { recursive: true, force: true });
    mkdirSync(path.join(root, "proc"), { recursive: true });
    mkdirSync(path.join(root, "sys"), { recursive: true });
    const tools = toolDir(path.join(root, "bin"));
    const r = await run(["smoke", "1"], { TOOLS: tools, PATH: tools, PROC: path.join(root, "proc"), SYS: path.join(root, "sys") });
    assert.equal(r.code, 0, r.stderr);
    assert.match(r.stdout, /^## smoke \(1 s\)$/m);
    const rows = table(r.stdout);
    assert.ok(Object.keys(rows).length >= 13, r.stdout);
    for (const [metric, row] of Object.entries(rows))
        assert.equal(row.value, "n/a", `${metric}: ${row.value}`);
    for (const metric of ["plasmashell CPU %", "plasmashell PSS MiB", "kscreenlocker_greet CPU %", "AMD GPU busy %",
        "AMD GPU power W", "NVIDIA GPU busy %", "NVIDIA GPU power W", "frames per minute"])
        assert.ok(metric in rows, `row ${metric}`);
    // Without a journal line there is the one n/a frames row and no frames-counted row.
    assert.equal(Object.keys(rows).filter((k) => k.startsWith("frames ")).length, 1);
});

// Runs the script for one second with a journal of the given lines and no other source; the frame-time rows and the
// frame counter's.
async function frameRows(name, lines) {
    const root = path.join(scratch, name);
    rmSync(root, { recursive: true, force: true });
    mkdirSync(path.join(root, "proc"), { recursive: true });
    const tools = toolDir(path.join(root, "bin"));
    write(path.join(root, "journal"), lines.map((line) => line + "\n").join(""));
    write(path.join(root, "stubs/journalctl"), `#!${path.join(tools, "bash")}\ncat '${path.join(root, "journal")}'\n`, 0o755);
    const r = await run(["frames", "1"], { TOOLS: tools, PATH: `${path.join(root, "stubs")}:${tools}`, PROC: path.join(root, "proc"), SYS: root });
    assert.equal(r.code, 0, r.stderr);
    return Object.fromEntries(Object.entries(table(r.stdout)).filter(([metric]) => /^(GPU frame time|longest frame|frames )/.test(metric)));
}

// Lines of plasmashell 6.8 with Qt 6.12, two desktops in an orbit, with QSG_RHI_PROFILE=1 and
// QT_LOGGING_RULES=qt.scenegraph.time.renderloop=true, as the journal holds them.
const loop = "qt.scenegraph.time.renderloop: ";
const frames = [
    "[window 0x55555728f000][render thread 0x7fffd0005dd0] syncAndRender: start, elapsed since last call: 118 ms",
    "[window 0x7fffd800cb70][render thread 0x7fffd0003de0] syncAndRender: frame rendered in 24ms, sync=0, render=0, swap=24",
    "[window 0x7fffd800cb70][render thread 0x7fffd0003de0] syncAndRender: last retrieved GPU frame time was 1.6152 ms",
    "[window 0x7fffd800cb70][gui thread] Frame prepared, polish=0 ms, lock=0 ms, blockedForSync=46 ms, animations=0 ms",
    "[window 0x55555728f000][render thread 0x7fffd0005dd0] syncAndRender: frame rendered in 15ms, sync=0, render=0, swap=15",
    "[window 0x55555728f000][render thread 0x7fffd0005dd0] syncAndRender: last retrieved GPU frame time was 0.9202 ms",
    "[window 0x7fffd800cb70][render thread 0x7fffd0003de0] syncAndRender: frame rendered in 187ms, sync=0, render=0, swap=187",
    "[window 0x7fffd800cb70][render thread 0x7fffd0003de0] syncAndRender: last retrieved GPU frame time was 1.7506 ms",
    "[window 0x55555728f000][render thread 0x7fffd0005dd0] syncAndRender: frame rendered in 25ms, sync=0, render=0, swap=25",
    "[window 0x55555728f000][render thread 0x7fffd0005dd0] syncAndRender: last retrieved GPU frame time was 1.1513 ms",
    "[window 0x55555728f000][render thread 0x7fffd0005dd0] syncAndRender: frame rendered in 19ms, sync=0, render=0, swap=19",
    "[window 0x55555728f000][render thread 0x7fffd0005dd0] syncAndRender: last retrieved GPU frame time was 3.5668 ms",
].map((line) => loop + line);
const counter = "qml: earthlive-pacing app=plasmashell screen=DP-1 fpm=3.0 updates_pm=3.0 interval_ms=20536.1 paused=false reasons=-";
const valuesOf = (rows) => Object.fromEntries(Object.entries(rows).map(([metric, row]) => [metric, row.value]));

test("frame times: mean, largest value and number of frames per window", async () => {
    const rows = await frameRows("frame-times", [...frames, counter]);
    assert.deepEqual(valuesOf(rows), {
        "frames per minute (app=plasmashell screen=DP-1)": "3.00",
        "frames counted (app=plasmashell screen=DP-1)": "3.0",
        "GPU frame time ms (window 0x55555728f000)": "mean 1.88, largest 3.57",
        "GPU frame time ms (window 0x7fffd800cb70)": "mean 1.68, largest 1.75",
        "longest frame ms (window 0x55555728f000)": "25",
        "longest frame ms (window 0x7fffd800cb70)": "187",
    });
    assert.match(rows["GPU frame time ms (window 0x55555728f000)"].source, /, 3 frames$/);
    assert.match(rows["GPU frame time ms (window 0x7fffd800cb70)"].source, /, 2 frames$/);
    assert.match(rows["longest frame ms (window 0x55555728f000)"].source, /largest of 3 frames$/);
    assert.match(rows["longest frame ms (window 0x7fffd800cb70)"].source, /largest of 2 frames$/);
});

test("frame times without QSG_RHI_PROFILE: the longest frame alone", async () => {
    const rows = await frameRows("frame-times-no-gpu", frames.filter((line) => !line.includes("GPU frame time")));
    assert.deepEqual(valuesOf(rows), {
        "frames per minute": "n/a",
        "GPU frame time ms": "n/a",
        "longest frame ms (window 0x55555728f000)": "25",
        "longest frame ms (window 0x7fffd800cb70)": "187",
    });
    assert.match(rows["GPU frame time ms"].source, /QSG_RHI_PROFILE=1/);
});

test("frame times with no line of either kind: one n/a row for each", async () => {
    const rows = await frameRows("frame-times-none", [counter]);
    assert.deepEqual(valuesOf(rows), {
        "frames per minute (app=plasmashell screen=DP-1)": "3.00",
        "frames counted (app=plasmashell screen=DP-1)": "3.0",
        "GPU frame time ms": "n/a",
        "longest frame ms": "n/a",
    });
    assert.match(rows["longest frame ms"].source, /QT_LOGGING_RULES=/);
});

test("frame times: lines cut off or without a number are skipped", async () => {
    const thread = loop + "[window 0x55555728f000][render thread 0x7fffd0005dd0] syncAndRender: ";
    const rows = await frameRows("frame-times-cut", [
        thread + "frame rendered in 9ms, sync=0, render=0, swap=9",
        thread + "frame rendered in 99",
        thread + "frame rendered in ms, sync=0",
        thread + "frame rendered in 1e3ms, sync=0, render=0, swap=9",
        thread + "last retrieved GPU frame time was 2.5000 ms",
        thread + "last retrieved GPU frame time was 77.12",
        thread + "last retrieved GPU frame time was nan ms",
        loop + "[window 0x5555 syncAndRender: frame rendered in 88ms, sync=0",
        loop + "syncAndRender: last retrieved GPU frame time was 66.0000 ms",
    ]);
    assert.deepEqual(valuesOf(rows), {
        "frames per minute": "n/a",
        "GPU frame time ms (window 0x55555728f000)": "mean 2.50, largest 2.50",
        "longest frame ms (window 0x55555728f000)": "9",
    });
    assert.match(rows["GPU frame time ms (window 0x55555728f000)"].source, /, 1 frames$/);
    assert.match(rows["longest frame ms (window 0x55555728f000)"].source, /largest of 1 frames$/);
});

test("frame times: a frame of 0 ms is a frame", async () => {
    const rows = await frameRows("frame-times-zero", [
        loop + "[window 0x5a][render thread 0x7fffd0005dd0] syncAndRender: frame rendered in 0ms, sync=0, render=0, swap=0",
        loop + "[window 0x5a][render thread 0x7fffd0005dd0] syncAndRender: last retrieved GPU frame time was 0.0000 ms",
        loop + "[window 0x5a][render thread 0x7fffd0005dd0] syncAndRender: frame rendered in 0ms, sync=0, render=0, swap=0",
    ]);
    assert.deepEqual(valuesOf(rows), {
        "frames per minute": "n/a",
        "GPU frame time ms (window 0x5a)": "mean 0.00, largest 0.00",
        "longest frame ms (window 0x5a)": "0",
    });
    assert.match(rows["longest frame ms (window 0x5a)"].source, /largest of 2 frames$/);
});

// A process of a fixture /proc with 2000 ticks of CPU time, the given proportional set size and the given command line.
function writeProcess(proc, pid, comm, pssKib, commandLine) {
    write(path.join(proc, `${pid}/comm`), comm + "\n");
    write(path.join(proc, `${pid}/stat`), statLine(pid, comm, 1500, 500));
    write(path.join(proc, `${pid}/smaps_rollup`), `Rss: 1 kB\nPss: ${pssKib} kB\n`);
    if (commandLine)
        write(path.join(proc, `${pid}/cmdline`), commandLine.map((word) => word + "\0").join(""));
}

test("the wrapped programs of nixpkgs are found by the kernel's name of them", async () => {
    const root = path.join(scratch, "wrapped");
    rmSync(root, { recursive: true, force: true });
    const proc = path.join(root, "proc"), stubs = path.join(root, "stubs");
    const tools = toolDir(path.join(root, "bin"));
    // .plasmashell-wrapped and .kscreenlocker_greet-wrapped, cut to 15 characters.
    writeProcess(proc, 4242, ".plasmashell-wr", 204800, ["/run/current-system/sw/bin/plasmashell", "--no-respawn"]);
    writeProcess(proc, 5151, ".kscreenlocker_", 51200, ["kscreenlocker_greet"]);
    writeProcess(proc, 6000, ".plasmashell-xx", 1024, ["plasmashell"]);
    write(path.join(stubs, "nvidia-smi"), `#!${path.join(tools, "bash")}
[ "$*" = "-q -d PIDS" ] || exit 1
for p in "4242 149" "5151 348"; do
    printf '        Process ID                        : %s\\n            Used GPU Memory               : %s MiB\\n' $p
done
`, 0o755);
    const r = await run(["wrapped", "1"], { TOOLS: tools, PATH: `${stubs}:${tools}`, PROC: proc, SYS: root });
    assert.equal(r.code, 0, r.stderr);
    const rows = table(r.stdout);
    for (const [name, pid, pss, gpu] of [["plasmashell", 4242, "200.0", "149 MiB"], ["kscreenlocker_greet", 5151, "50.0", "348 MiB"]]) {
        assert.deepEqual(rows[`${name} CPU %`], { value: "0.00", source: `/proc/${pid}/stat, 1 s` });
        assert.equal(rows[`${name} PSS MiB`].value, pss);
        assert.equal(rows[`${name} GPU memory (NVIDIA)`].value, gpu);
    }
});

// On NixOS the lock screen's greeter and its workers have the same name for the kernel.
const wrappedGreeter = ".kscreenlocker_";
const greeterRows = ["CPU %", "PSS MiB", "GPU memory MiB (AMD)", "GPU memory (NVIDIA)"].map((row) => `kscreenlocker_greet ${row}`);

// Runs the script for the given seconds on a fixture /proc that `build` fills and no other source; `during` runs 1.5 s
// after its start.
async function measureProc(name, seconds, build, during) {
    const root = path.join(scratch, name);
    rmSync(root, { recursive: true, force: true });
    const proc = path.join(root, "proc");
    mkdirSync(proc, { recursive: true });
    const tools = toolDir(path.join(root, "bin"));
    build(proc);
    const pending = run([name, String(seconds)], { TOOLS: tools, PATH: tools, PROC: proc, SYS: root });
    if (during) {
        await new Promise((resolve) => setTimeout(resolve, 1500));
        during(proc);
    }
    const r = await pending;
    assert.equal(r.code, 0, r.stderr);
    assert.equal(r.stderr, "");
    return table(r.stdout);
}

test("the lock screen's greeter is told from workers with higher PIDs", async () => {
    const rows = await measureProc("greeter-below", 3, (proc) => {
        writeProcess(proc, 5151, wrappedGreeter, 51200, ["kscreenlocker_greet", "--graceTime", "5000"]);
        write(path.join(proc, "5151/fdinfo/12"), "drm-driver:\tamdgpu\ndrm-client-id:\t7\ndrm-memory-vram:\t51200 KiB\n");
        for (const pid of [5160, 5161])
            writeProcess(proc, pid, wrappedGreeter, 1024, ["/nix/store/x-kscreenlocker/libexec/kscreenlocker_worker"]);
    }, (proc) => write(path.join(proc, "5151/stat"), statLine(5151, wrappedGreeter, 1560, 540)));
    assert.match(rows["kscreenlocker_greet CPU %"].source, /^\/proc\/5151\/stat, 3 s$/);
    assert.ok(Number(rows["kscreenlocker_greet CPU %"].value) > 0, rows["kscreenlocker_greet CPU %"].value);
    assert.deepEqual(rows["kscreenlocker_greet PSS MiB"], { value: "50.0", source: "/proc/5151/smaps_rollup" });
    assert.deepEqual(rows["kscreenlocker_greet GPU memory MiB (AMD)"], { value: "50.0", source: "/proc/5151/fdinfo drm-memory-vram" });
});

test("the greeter is found by every form of its command line, and a process without one does not count", async () => {
    const forms = ["kscreenlocker_greet", ".kscreenlocker_greet-wrapped", "/nix/store/x-kscreenlocker/libexec/kscreenlocker_greet",
        "/nix/store/x-kscreenlocker/libexec/.kscreenlocker_greet-wrapped"];
    await Promise.all(forms.map(async (form, i) => {
        const rows = await measureProc(`greeter-form-${i}`, 1, (proc) => {
            writeProcess(proc, 5140, wrappedGreeter, 1024, ["kscreenlocker_worker"]);
            writeProcess(proc, 5151, wrappedGreeter, 51200, [form, "--testing"]);
            writeProcess(proc, 5160, wrappedGreeter, 1024, []); // a zombie: an empty file
            writeProcess(proc, 5161, wrappedGreeter, 1024); // ended after its name was read: no file
        });
        assert.match(rows["kscreenlocker_greet CPU %"].source, /^\/proc\/5151\/stat/, form);
        assert.equal(rows["kscreenlocker_greet PSS MiB"].value, "50.0", form);
    }));
});

test("workers alone are no lock screen", async () => {
    const rows = await measureProc("workers-alone", 1, (proc) => {
        for (const pid of [5160, 5161])
            writeProcess(proc, pid, wrappedGreeter, 1024, ["kscreenlocker_worker"]);
    });
    for (const row of greeterRows)
        assert.deepEqual(rows[row], { value: "n/a", source: "no kscreenlocker_greet process of this user" });
});

test("files that the kernel refuses are named with the reason", { skip: process.getuid() === 0 && "root reads every file" }, async () => {
    const proc = path.join(scratch, "refused/proc");
    const refused = [[path.join(proc, "5151/smaps_rollup"), 0o644], [path.join(proc, "5151/fdinfo"), 0o755]];
    try {
        const rows = await measureProc("refused", 1, (proc) => {
            writeProcess(proc, 5151, wrappedGreeter, 51200, ["kscreenlocker_greet"]);
            write(path.join(proc, "5151/fdinfo/12"), "drm-client-id:\t7\ndrm-memory-vram:\t51200 KiB\n");
            for (const [file] of refused)
                chmodSync(file, 0o000);
        });
        assert.deepEqual(rows["kscreenlocker_greet CPU %"], { value: "0.00", source: "/proc/5151/stat, 1 s" });
        assert.deepEqual(rows["kscreenlocker_greet PSS MiB"],
            { value: "n/a", source: "/proc/5151/smaps_rollup: permission denied, readable as root" });
        assert.deepEqual(rows["kscreenlocker_greet GPU memory MiB (AMD)"],
            { value: "n/a", source: "/proc/5151/fdinfo: permission denied, readable as root" });
    } finally {
        for (const [file, mode] of refused)
            if (existsSync(file))
                chmodSync(file, mode); // or the next run cannot delete the tree
    }
});

test("files that are gone keep their plain source", async () => {
    const rows = await measureProc("gone", 1, (proc) => {
        writeProcess(proc, 5151, wrappedGreeter, 51200, ["kscreenlocker_greet"]);
        rmSync(path.join(proc, "5151/smaps_rollup"));
    });
    assert.deepEqual(rows["kscreenlocker_greet PSS MiB"], { value: "n/a", source: "/proc/5151/smaps_rollup" });
    assert.deepEqual(rows["kscreenlocker_greet GPU memory MiB (AMD)"], { value: "n/a", source: "/proc/5151/fdinfo drm-memory-vram" });
});

test("the newest of several processes has the highest PID as a number", async () => {
    const root = path.join(scratch, "newest");
    rmSync(root, { recursive: true, force: true });
    const proc = path.join(root, "proc");
    const tools = toolDir(path.join(root, "bin"));
    writeProcess(proc, 9999, "plasmashell", 1024);
    writeProcess(proc, 10000, "plasmashell", 2048);
    mkdirSync(path.join(proc, "10001")); // ended after the directory was listed: no comm
    const r = await run(["newest", "1"], { TOOLS: tools, PATH: tools, PROC: proc, SYS: root });
    assert.equal(r.code, 0, r.stderr);
    assert.equal(r.stderr, "");
    const rows = table(r.stdout);
    assert.match(rows["plasmashell CPU %"].source, /^\/proc\/10000\/stat/);
    assert.equal(rows["plasmashell PSS MiB"].value, "2.0");
});

test("the samples are timed from the start of the run: a slow nvidia-smi shortens the waits", async () => {
    const root = path.join(scratch, "schedule");
    rmSync(root, { recursive: true, force: true });
    const stubs = path.join(root, "stubs"), waits = path.join(root, "waits");
    mkdirSync(path.join(root, "proc"), { recursive: true });
    const tools = toolDir(path.join(root, "bin"));
    const bash = path.join(tools, "bash"), sleep = path.join(tools, "sleep");
    write(waits, "");
    write(path.join(stubs, "nvidia-smi"), `#!${bash}\n'${sleep}' 0.5\necho '12, 45.50'\n`, 0o755);
    write(path.join(stubs, "sleep"), `#!${bash}\necho "$1" >>'${waits}'\nexec '${sleep}' "$1"\n`, 0o755);
    const r = await run(["schedule", "3"], { TOOLS: tools, PATH: `${stubs}:${tools}`, PROC: path.join(root, "proc"), SYS: root });
    assert.equal(r.code, 0, r.stderr);
    assert.match(table(r.stdout)["NVIDIA GPU busy % (gpu 0)"].source, /mean of 4$/);
    // Each sample takes at least 0.5 s, so at most 0.5 s are left until the next one is due. A busy host leaves less
    // or nothing, so neither the number of waits nor the length of the run is checked.
    const recorded = readFileSync(waits, "utf8").split("\n").filter(Boolean).map(Number);
    for (const wait of recorded)
        assert.ok(wait > 0 && wait <= 0.51, `waits ${recorded.join(", ")}`);
});

test("usage errors exit 2", async () => {
    const root = path.join(scratch, "usage");
    rmSync(root, { recursive: true, force: true });
    const tools = toolDir(path.join(root, "bin"));
    for (const args of [[], ["label"], ["label", "0"], ["label", "x"], ["--delay", "label", "2"]]) {
        const r = await run(args, { TOOLS: tools, PATH: tools, PROC: root, SYS: root });
        assert.equal(r.code, 2, `${args.join(" ")}: ${r.stdout}`);
    }
});

test("fixture tree: the table shows the values the fixtures imply", async () => {
    const root = path.join(scratch, "fixture");
    rmSync(root, { recursive: true, force: true });
    const proc = path.join(root, "proc"), sys = path.join(root, "sys");
    const tools = toolDir(path.join(root, "bin"));
    const stubs = path.join(root, "stubs");

    // plasmashell (pid 4242): 1000 + 500 ticks, then 100 more while the run lasts.
    write(path.join(proc, "4242/comm"), "plasmashell\n");
    write(path.join(proc, "4242/stat"), statLine(4242, "plasma shell)", 1000, 500));
    write(path.join(proc, "4242/smaps_rollup"),
        "55d0c0de0000-7ffd0000f000 ---p 00000000 00:00 0                          [rollup]\nRss:              307200 kB\nPss:              204800 kB\nPss_Anon:         102400 kB\n");
    // Two open DRM files of client 7 (counted once) and one of client 8, plus a non-DRM fd.
    const drm = (id, vram) => `pos:\t0\nflags:\t02100002\nmnt_id:\t26\nino:\t1037\ndrm-driver:\tamdgpu\ndrm-client-id:\t${id}\ndrm-pdev:\t0000:03:00.0\ndrm-memory-vram:\t${vram}\ndrm-memory-gtt:\t2048 KiB\n`;
    write(path.join(proc, "4242/fdinfo/12"), drm(7, "51200 KiB"));
    write(path.join(proc, "4242/fdinfo/13"), drm(7, "51200 KiB"));
    write(path.join(proc, "4242/fdinfo/14"), drm(8, "10 MiB"));
    write(path.join(proc, "4242/fdinfo/3"), "pos:\t0\nflags:\t02\nmnt_id:\t15\nino:\t42\n");
    // Another user's process is ignored only by owner; an unrelated process by name.
    write(path.join(proc, "77/comm"), "kwin_wayland\n");
    write(path.join(proc, "77/stat"), statLine(77, "kwin_wayland", 5, 5));

    // AMD card1 with busy % and power; card0 without amdgpu files; a connector directory.
    write(path.join(sys, "class/drm/card1/device/gpu_busy_percent"), "17\n");
    write(path.join(sys, "class/drm/card1/device/hwmon/hwmon3/power1_average"), "23000000\n");
    mkdirSync(path.join(sys, "class/drm/card0/device"), { recursive: true });
    write(path.join(sys, "class/drm/card1-DP-1/device/gpu_busy_percent"), "99\n");

    write(path.join(stubs, "nvidia-smi"), `#!${path.join(tools, "bash")}
case "$*" in
    *--query-gpu=utilization.gpu,power.draw*) printf '12, 45.50\\n3, [N/A]\\n' ;;
    "-q -d PIDS") cat <<'EOF'

==============NVSMI LOG==============

Attached GPUs                             : 1
GPU 00000000:01:00.0
    Processes
        GPU instance ID                   : N/A
        Compute instance ID               : N/A
        Process ID                        : 4242
            Type                          : G
            Name                          : /usr/bin/plasmashell
            Used GPU Memory               : 123 MiB
EOF
    ;;
    *) exit 1 ;;
esac
`, 0o755);
    write(path.join(stubs, "journalctl"), `#!${path.join(tools, "bash")}
case "$*" in
    "--user --since @"*" --until @"*" -o cat") ;;
    *) exit 1 ;;
esac
cat <<'EOF'
qml: earthlive-pacing app=plasmashell screen=DP-1 fpm=3.0 updates_pm=3.0 interval_ms=20536.1 paused=false reasons=-
qml: earthlive-pacing app=plasmashell screen=DP-1 fpm=2.0 updates_pm=2.0 interval_ms=20536.1 paused=false reasons=-
qml: earthlive-pacing app=plasmashell screen=DP-2 fpm=2.9 updates_pm=2.9 interval_ms=20536.1 paused=false reasons=-
js: earthlive-pacing app=kscreenlocker_greet screen=DP-1 fpm=0.0 updates_pm=2.9 interval_ms=20536.1 paused=false reasons=-
an unrelated line fpm=99
EOF
`, 0o755);

    const pending = run(["fixture", "3"], { TOOLS: tools, PATH: `${stubs}:${tools}`, PROC: proc, SYS: sys });
    // The lock screen starts during the run; plasmashell uses 100 ticks of CPU.
    await new Promise((resolve) => setTimeout(resolve, 500));
    // The kernel truncates comm to 15 characters (TASK_COMM_LEN).
    write(path.join(proc, "5151/comm"), "kscreenlocker_g\n");
    write(path.join(proc, "5151/stat"), statLine(5151, "kscreenlocker_g", 40, 10));
    write(path.join(proc, "5151/smaps_rollup"), "Rss: 1 kB\nPss:               51200 kB\n");
    await new Promise((resolve) => setTimeout(resolve, 1000));
    write(path.join(proc, "4242/stat"), statLine(4242, "plasma shell)", 1060, 540));
    const r = await pending;
    assert.equal(r.code, 0, r.stderr);
    const rows = table(r.stdout);

    // 100 ticks over the run of 3 s. The measured span differs from it by the moments at which the first and the last
    // sample read the process; the bounds are wide because this checks the parsing, not the timing.
    const cpu = Number(rows["plasmashell CPU %"].value);
    const nominal = 100 / clockTicks() / 3 * 100;
    assert.ok(cpu > nominal * 0.6 && cpu < nominal * 1.4, `plasmashell CPU ${cpu}, about ${nominal}`);
    assert.match(rows["plasmashell CPU %"].source, /^\/proc\/4242\/stat, 3 s$/);
    assert.equal(rows["plasmashell PSS MiB"].value, "200.0");
    assert.equal(rows["plasmashell GPU memory MiB (AMD)"].value, "60.0");
    assert.equal(rows["plasmashell GPU memory (NVIDIA)"].value, "123 MiB");

    assert.equal(rows["kscreenlocker_greet CPU %"].value, "0.00");
    assert.match(rows["kscreenlocker_greet CPU %"].source, /part of the run/);
    assert.equal(rows["kscreenlocker_greet PSS MiB"].value, "50.0");
    assert.equal(rows["kscreenlocker_greet GPU memory MiB (AMD)"].value, "n/a");
    assert.equal(rows["kscreenlocker_greet GPU memory (NVIDIA)"].value, "n/a");

    assert.equal(rows["AMD GPU busy % (card1)"].value, "17.0");
    assert.equal(rows["AMD GPU power W (card1)"].value, "23.00");
    assert.ok(!("AMD GPU busy % (card0)" in rows));
    assert.ok(!Object.keys(rows).some((k) => k.includes("card1-DP-1")));
    assert.equal(rows["NVIDIA GPU busy % (gpu 0)"].value, "12.0");
    assert.equal(rows["NVIDIA GPU busy % (gpu 1)"].value, "3.0");
    assert.equal(rows["NVIDIA GPU power W (gpu 0)"].value, "45.50");
    assert.ok(!("NVIDIA GPU power W (gpu 1)" in rows), "[N/A] power is skipped");

    assert.equal(rows["frames per minute (app=plasmashell screen=DP-1)"].value, "2.50");
    assert.equal(rows["frames per minute (app=plasmashell screen=DP-2)"].value, "2.90");
    assert.equal(rows["frames per minute (app=kscreenlocker_greet screen=DP-1)"].value, "0.00");
    assert.equal(Object.keys(rows).filter((k) => k.startsWith("frames per minute")).length, 3);
    // The frames counted: the sum of each instance's one-minute fpm values.
    assert.equal(rows["frames counted (app=plasmashell screen=DP-1)"].value, "5.0");
    assert.equal(rows["frames counted (app=plasmashell screen=DP-2)"].value, "2.9");
    assert.equal(rows["frames counted (app=kscreenlocker_greet screen=DP-1)"].value, "0.0");
    assert.match(rows["frames counted (app=plasmashell screen=DP-1)"].source, /sum of 2 one-minute periods/);
    assert.equal(Object.keys(rows).filter((k) => k.startsWith("frames counted")).length, 3);
});
