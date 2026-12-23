#!/usr/bin/env bash
# Assemble the installable wallpaper package in build/package/ and compile every
# GLSL source under shaders/ to a .qsb file in build/package/contents/shaders/.
#
# qsb targets: SPIR-V (always generated; used by the Vulkan RHI) plus GLSL 150
# (OpenGL core profile), 120 (desktop OpenGL compatibility contexts) and 100 es
# (OpenGL ES contexts). HLSL and MSL are omitted: Plasma runs on Linux only.
# The shaders of the ISS's model use centroid interpolation, which GLSL 100 es does not have,
# and get GLSL 300 es in addition.
#
# Reads the working tree directly (no git), so untracked files are included.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

out=build/package
shader_out="$out/contents/shaders"

rm -rf "$out"
mkdir -p "$out"
cp -R package/. "$out/"
mkdir -p "$shader_out"

shopt -s nullglob
sources=(shaders/*.frag shaders/*.vert)
shopt -u nullglob

if [ "${#sources[@]}" -eq 0 ]; then
    echo "build: no shader sources found under shaders/" >&2
    exit 1
fi

failed=0
for src in "${sources[@]}"; do
    name=$(basename "$src")
    args=(--glsl "100 es,120,150")
    case "$src" in
        shaders/issmodel.*) args=(--glsl "100 es,300 es,120,150") ;;
    esac
    case "$src" in
        *.vert) args+=(-b) ;;
    esac
    if qsb "${args[@]}" -o "$shader_out/$name.qsb" "$src"; then
        echo "build: compiled $src -> $shader_out/$name.qsb"
    else
        echo "build: qsb failed for $src" >&2
        failed=1
    fi
done

if [ "$failed" -ne 0 ]; then
    echo "build: shader compilation failed" >&2
    exit 1
fi

echo "build: package assembled in $out"
