// SPDX-License-Identifier: MIT
//
// The constellation figures, fragment stage: one device pixel of a line's quad
// (shaders/skylines.vert). The line's coverage of the pixel is box-filtered at the pixel centre,
// clamp(0.5 · lineWidth + 0.5 − distance, 0, 1), so a line of any slope keeps its weight. The
// Earth hides the line with the renderer's own limb coverage (shaders/earth.frag, docs/renderer.md
// "Per-pixel work"): the line's alpha is multiplied by the part of the pixel the Earth does not
// cover, so no pixel of the Earth's disc changes. The output is premultiplied for the item's
// normal blending over what lies below, as upstream's transparent line material. No discard.
//
// Mesh layout, line table, uniforms and the Earth Now attribution of colour and opacity (commit
// 3688d667ab5c31df7db08966ccb49c839b381006, web/index.html lines 1676–1677 and 1780–1781, MIT):
// see shaders/skylines.vert. Both stages declare the same uniform block.
#version 440

layout(location = 0) in vec2 vPix;
layout(location = 1) in vec4 vEnds;

layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    mat4 skyToEarth;      // J2000.0 sky vector → Earth-fixed direction (rotation, w = 0)
    vec3 camPos;          // camera position, Earth radii
    vec3 camForward;      // unit view direction
    vec3 camRight;        // unit screen right
    vec3 camUp;           // unit screen up
    vec4 planeMap;        // tangent plane (a, b) at the item's top-left, and its extent
    float planePerPixel;  // tangent-plane size of one device pixel
    vec2 pixelSize;       // item size, device px
    float segments;       // N, the segments of the table
    float segmentsPerRow; // segments per table row
    vec2 tableSize;       // line table size, texels
    float dpr;            // device pixels per item pixel
    float lineWidth;      // line width, device px
    vec4 lineColour;      // sRGB colour, alpha = opacity
};

void main()
{
    // The pixel this fragment covers and its distance from the line.
    vec2 pix = floor(vPix) + 0.5;
    vec2 a = vEnds.xy;
    vec2 ab = vEnds.zw - a;
    float t = clamp(dot(pix - a, ab) / max(dot(ab, ab), 1e-6), 0.0, 1.0);
    float dist = length(pix - (a + t * ab));
    float cover = clamp(0.5 * lineWidth + 0.5 - dist, 0.0, 1.0);

    // The view ray through the pixel centre and the Earth's coverage of the pixel, exactly as
    // shaders/earth.frag computes its limb coverage.
    vec2 uv = pix / pixelSize;
    vec3 q = camForward + (planeMap.x + uv.x * planeMap.z) * camRight + (planeMap.y + uv.y * planeMap.w) * camUp;
    float qLen = length(q);
    vec3 d = q / qLen;
    float tca = -dot(camPos, d);
    float m = sqrt(max(dot(camPos, camPos) - tca * tca, 0.0));
    float pixelAngle = planePerPixel / qLen;
    float coverage = tca > 0.0 ? clamp(0.5 + (1.0 - m) / (pixelAngle * tca), 0.0, 1.0) : 0.0;

    float alpha = cover * lineColour.a * (1.0 - coverage);
    fragColor = vec4(lineColour.rgb * alpha, alpha) * qt_Opacity;
}
