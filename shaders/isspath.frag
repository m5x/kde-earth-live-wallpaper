// SPDX-License-Identifier: MIT
//
// The path of the International Space Station, fragment stage: one device pixel of the ribbon
// (shaders/isspath.vert). The line's coverage of the pixel is box-filtered, clamp(halfWidth + 0.5 −
// distance, 0, 1). Its brightness rises from 0.12 to 0.37 towards the station, falls from 0.75 to 0.225
// ahead of it, and fades in and out over 3 % of the path at both ends. The globe hides it: where the
// point lies behind the nearest approach of its line of sight to the Earth's centre, it is faded by that
// approach, from nothing at 1.000 Earth radii to full at 1.004; a line of sight that leads away from the
// Earth hides nothing. The output adds light to what lies below
// (alpha 0 in the premultiplied colour), as upstream's additive line material. No discard.
//
// Mesh, path, uniforms and the Earth Now attribution of span, colour and brightness (commit
// 3688d667ab5c31df7db08966ccb49c839b381006, web/iss.js lines 46–62, MIT): see shaders/isspath.vert.
// Both stages declare the same uniform block.
#version 440

layout(location = 0) in vec3 vWorld;
layout(location = 1) in float vAlong;
layout(location = 2) in vec2 vSide;

layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    mat4 p0;              // the 32 points (shaders/isspath.vert)
    mat4 p1;
    mat4 p2;
    mat4 p3;
    mat4 p4;
    mat4 p5;
    mat4 p6;
    mat4 p7;
    vec3 camPos;          // camera position, Earth radii
    vec3 camForward;      // unit view direction
    vec3 camRight;        // unit screen right
    vec3 camUp;           // unit screen up
    vec4 planeMap;        // tangent plane (a, b) at the item's top-left, and its extent
    vec2 pixelSize;       // item size, device px
    float dpr;            // device pixels per item pixel
    float halfWidth;      // half of the line's width, device px
    float now;            // the station's place along the path, 0 to 1
    vec3 lineColour;      // the line's colour at brightness 1
};

const float LIMB_INNER = 1.0;
const float LIMB_OUTER = 1.004;
const float END_FADE = 0.03;

void main()
{
    // The line of sight to the point: how far it is, where the line comes nearest to the Earth's centre
    // (behind the camera while it leads away from the Earth) and how near.
    vec3 d = vWorld - camPos;
    float l = length(d);
    d /= l;
    float nearest = -dot(camPos, d);
    float miss = length(camPos + d * nearest);
    float seen = nearest <= 0.0 || l < nearest ? 1.0 : smoothstep(LIMB_INNER, LIMB_OUTER, miss);

    float brightness = vAlong < now ? 0.12 + 0.25 * vAlong / now : 0.75 * (1.0 - 0.7 * (vAlong - now) / (1.0 - now));
    float ends = smoothstep(0.0, END_FADE, vAlong) * smoothstep(0.0, END_FADE, 1.0 - vAlong);
    float cover = clamp(halfWidth + 0.5 - abs(vSide.x / vSide.y), 0.0, 1.0);
    fragColor = vec4(lineColour * brightness * ends * cover * seen, 0.0) * qt_Opacity;
}
