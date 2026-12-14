// SPDX-License-Identifier: MIT
//
// The constellation figures, vertex stage: places one screen-aligned quad per line segment of the
// line table (package/contents/textures/sky-lines.png) around the segment's image between its two
// stars' true directions. The quad's fragments (shaders/skylines.frag) draw the line box-filtered,
// hidden by the Earth's limb, over what lies below. See docs/renderer.md "Constellations and
// deep-sky objects".
//
// Mesh: a GridMesh of resolution (4·N − 1, 1) for N segments; every 4 vertex columns belong to one
// segment. Columns 1 and 2 are the quad's ends at the start and at the end of the segment (top row
// and bottom row on the two sides of the line); column 0 collapses onto the start's top corner and
// column 3 onto the end's bottom corner, extended by half the quad's width beyond each end, so the
// cells between two quads have no area.
//
// Line table: 4 RGB8 texels per segment, segmentsPerRow segments per row, zero padding: RA and Dec
// of the start, then RA and Dec of the end (J2000.0), each a 24-bit value (R = high byte), RA as
// round(RA / 360° · 2^24) mod 2^24 and Dec as round((Dec + 90°) / 180° · (2^24 − 1))
// (data/sky-tables.mjs). The texels are read in this stage at their centres without filtering.
//
// Position: each end is the J2000.0 sky vector latLonToVec(Dec, RA) mapped to its Earth-fixed
// direction by skyToEarth (sky.mjs skyMatrix, as for the stars, shaders/stars.vert). The ends are
// at infinity: only the directions are projected. An end within 0.02 of the plane through the
// camera (or behind it) is moved along the chord between the two directions to 0.02 in front of
// it; the chord projects onto the same image line as the great circle between the stars. A segment
// with both ends behind that plane gets a quad far outside the item.
//
// Colour 0x7f9bd0 and opacity 0.34 · (0.5 + 0.5 · dark) are Earth Now's (https://github.com/Hensobo/
// earth-now, commit 3688d667ab5c31df7db08966ccb49c839b381006, web/index.html lines 1676–1677 and
// 1780–1781, the line material and its opacity), Copyright (c) 2026 Henning Sobota, MIT License;
// full text in LICENSE. The width is lineWidth device pixels (the device pixel ratio: one logical
// pixel, as upstream's WebGL lines).
#version 440

layout(location = 0) in vec4 qt_Vertex;
layout(location = 1) in vec2 qt_MultiTexCoord0;

layout(location = 0) out vec2 vPix;   // device px of this vertex in the item
layout(location = 1) out vec4 vEnds;  // both ends of the line, device px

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

layout(binding = 1) uniform sampler2D lineTable;

const float PI = 3.14159265358979;
const float DEG = PI / 180.0;
// The nearest an end may come to the plane through the camera, as a direction's component along
// the view direction.
const float NEAR = 0.02;

// A 24-bit value from a nearest-filtered RGB8 texel (R = high byte).
float decode24(vec3 c)
{
    vec3 b = floor(c * 255.0 + 0.5);
    return b.r * 65536.0 + b.g * 256.0 + b.b;
}

// The texel at column x, row y of the line table, at its centre, without filtering.
vec3 tableTexel(float x, float y)
{
    return textureLod(lineTable, vec2((x + 0.5) / tableSize.x, (y + 0.5) / tableSize.y), 0.0).rgb;
}

// The Earth-fixed direction of end k (0 or 1) of segment s.
vec3 endDirection(float s, float k)
{
    float row = floor(s / segmentsPerRow);
    float x0 = (s - row * segmentsPerRow) * 4.0 + 2.0 * k;
    float ra = decode24(tableTexel(x0, row)) / 16777216.0 * 2.0 * PI;
    float dec = (decode24(tableTexel(x0 + 1.0, row)) / 16777215.0 * 180.0 - 90.0) * DEG;
    vec3 eq = vec3(cos(dec) * cos(ra), sin(dec), -cos(dec) * sin(ra));
    return (skyToEarth * vec4(eq, 0.0)).xyz;
}

// The place of a direction in front of the camera in the item, device px.
vec2 toPixels(vec3 e)
{
    float ef = dot(e, camForward);
    return vec2((dot(e, camRight) / ef - planeMap.x) / planeMap.z, (dot(e, camUp) / ef - planeMap.y) / planeMap.w) * pixelSize;
}

void main()
{
    float column = floor(qt_MultiTexCoord0.x * (4.0 * segments - 1.0) + 0.5);
    float s = floor(column / 4.0);
    float corner = column - 4.0 * s;
    float bottom = qt_MultiTexCoord0.y > 0.5 ? 1.0 : 0.0;

    vec3 e0 = endDirection(s, 0.0);
    vec3 e1 = endDirection(s, 1.0);
    float f0 = dot(e0, camForward);
    float f1 = dot(e1, camForward);
    bool hidden = f0 < NEAR && f1 < NEAR;
    if (!hidden && f0 < NEAR)
        e0 = mix(e0, e1, (NEAR - f0) / (f1 - f0));
    else if (!hidden && f1 < NEAR)
        e1 = mix(e0, e1, (NEAR - f0) / (f1 - f0));
    vec2 p0 = toPixels(e0);
    vec2 p1 = toPixels(e1);

    // The quad: half the line's width plus one pixel on each side and beyond each end.
    vec2 along = normalize(p1 - p0 + vec2(1e-6, 0.0));
    vec2 across = vec2(-along.y, along.x);
    float halfWidth = 0.5 * lineWidth + 1.0;
    vec2 p = corner < 1.5 ? p0 - along * halfWidth : p1 + along * halfWidth;
    float side = corner < 0.5 ? -1.0 : (corner > 2.5 ? 1.0 : (bottom > 0.5 ? 1.0 : -1.0));
    p += across * side * halfWidth;
    if (hidden)
        p = vec2(-1000.0);

    vPix = p;
    vEnds = vec4(p0, p1);
    gl_Position = qt_Matrix * vec4(p / dpr, 0.0, 1.0);
}
