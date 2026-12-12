# Development

Everything needed to build and check Earth Live comes from the repository's Nix flake. Nothing is
installed with apt or another system package manager.

## Prerequisites

- Nix with flakes enabled.
- A git checkout of this repository. Nix flake commands read the flake source from git, so they
  see only files that are tracked or staged: run `git add` on new files before `nix build` or
  `nix flake check`.

## Dev shell

```sh
nix develop
```

The shell provides Qt 6 (`qml`, `qmllint`, `qmltestrunner`), `qsb` from Qt Shader Tools,
`kpackagetool6`, the Plasma, Kirigami, KCMUtils and KSvg QML modules, Mesa (llvmpipe), Xvfb
(`xvfb-run`), `glxinfo`, ImageMagick (`magick`) and Node.js. It also sets the environment the gate
relies on: `QML_IMPORT_PATH` and `QT_PLUGIN_PATH` for those modules, the Mesa/glvnd variables that
select llvmpipe, `QSG_RHI_BACKEND=opengl` and `LANG=C.UTF-8`. The dev shell and the gate check
share one tool list and one environment in `flake.nix`.

Any command can run in the shell without entering it: `nix develop --command <command>`.

## Verification gate

```sh
nix develop --command tools/verify.sh
```

Every change must pass the gate. It runs, in order, and stops at the first failure:

- **(a) Shaders:** `tools/build.sh` assembles the package and compiles every shader with `qsb`.
- **(b) Lint:** `qmllint -E -W 0` on every `.qml` file under `package/`. `-E` uses
  `QML_IMPORT_PATH`; `-W 0` turns every warning, including unresolved imports, into a failure.
- **(c) Package:** `tools/check-metadata.mjs` validates `package/metadata.json`, then
  `kpackagetool6` installs the built package into a scratch data directory and the gate checks that
  the installed package lists the plugin and contains the metadata, the QML files and one `.qsb`
  per shader source.
- **(d) Render:** `tools/render-test.sh`, the headless render test described below.
- **(e) Node tests:** `node --test` over `tests/node/**/*.test.mjs`; it passes with no test files.

The gate ends with `gate: PASS (<seconds>s)`. It reads the working tree directly, including files
not yet tracked by git, writes only below `build/`, and needs no network access once the dev shell
is realised.

`nix flake check` runs the same `tools/verify.sh` in the Nix build sandbox (`checks.gate`, whose
output holds the gate log) and also builds the package (`checks.package`). Unlike the dev shell
command, it sees only git-tracked or staged files. To re-run a cached gate check:
`nix build .#checks.x86_64-linux.gate --rebuild -L`. Its verdict is the `gate: PASS` line in the
log: because the gate log records timings, Nix then reports that the rebuilt output differs and
exits with an error even when the gate passed.

## Building

- `tools/build.sh` copies `package/` to `build/package/` and compiles each `shaders/*.frag` and
  `shaders/*.vert` to `build/package/contents/shaders/<source name>.qsb`. Run it in the dev shell.
- `nix build` builds the same package into
  `result/share/plasma/wallpapers/io.github.m5x.earthlive`.

GLSL sources live in `shaders/`, outside `package/`, so they are not installed. Shaders use the
Qt 6 `ShaderEffect` interface (`#version 440`, `qt_TexCoord0` input, `fragColor` output, a `std140`
uniform block at binding 0 starting with `qt_Matrix` and `qt_Opacity`).

### qsb targets

`tools/build.sh` calls `qsb --glsl "100 es,120,150"`, and `qsb` always adds SPIR-V:

- **SPIR-V** for the Vulkan RHI;
- **GLSL 150** for OpenGL core profile contexts;
- **GLSL 120** for desktop OpenGL compatibility contexts;
- **GLSL 100 es** for OpenGL ES contexts.

HLSL and MSL are not generated because Plasma runs on Linux only. Vertex shaders are also compiled
with `-b` so they work with Qt Quick batching.

`.qsb` files are build products: they are git-ignored and never committed.

## Development install

On a Plasma desktop:

```sh
tools/dev-install.sh
```

The script builds the package (through `nix develop` when `qsb` is not on `PATH`) and installs it
for the current user with `kpackagetool6`, or upgrades it when it is already installed. A running
plasmashell keeps the version it loaded: reselect the wallpaper or restart the shell with
`systemctl --user restart plasma-plasmashell`.

## Headless rendering

`EarthView.qml` is pure Qt Quick, so the render test can load it without Plasma; `main.qml` is the
thin `WallpaperItem` wrapper around it.

The render test needs no GPU. It runs `qmltestrunner` with the `xcb` platform plugin on an Xvfb
display (`xvfb-run -a`), the OpenGL RHI, and Mesa's llvmpipe software rasterizer, selected through
the glvnd and Mesa variables the flake sets (`LD_LIBRARY_PATH`, `LIBGL_DRIVERS_PATH`,
`__EGL_VENDOR_LIBRARY_FILENAMES`, `__GLX_VENDOR_LIBRARY_NAME`, `LIBGL_ALWAYS_SOFTWARE`,
`GALLIUM_DRIVER`). The `offscreen` platform plugin does not work: Qt Quick falls back to its
software backend, the `ShaderEffect` stays uncompiled and the grab is blank, while a test that
checks neither would still report success. The render test therefore asserts the OpenGL RHI, and
the image comparison is what shows that rendering worked.

`tests/render/tst_earthview.qml` loads `build/package/contents/ui/EarthView.qml` at 128×64,
waits until the shader is compiled and a frame has been rendered, and saves the grab to
`build/render/earthview-gradient.png`. `tools/render-test.sh` checks that the Xvfb display uses
llvmpipe, runs the test, and compares the grab with `tests/render/reference/earthview-gradient.png`:
the sizes must match, and at most 0.5 % of the pixels may differ by more than 2 % in any channel. On
failure it leaves a difference mask in `build/render/earthview-gradient.diff.png`.

To regenerate the reference after an intended visual change:

```sh
nix develop --command tools/render-test.sh --update-reference
```

Look at the new image before committing it. An all-white or uniform image means rendering failed.

## Generated directories

- `build/package/`: the assembled package with compiled shaders.
- `build/render/`: the render test's grab, log and difference mask.
- `build/scratch/`: `HOME` and the XDG directories used by the gate and the render test, so Qt
  caches and the `kpackagetool6` test install stay inside the repository.
- `result`: the `nix build` output link.

All of them are git-ignored.
