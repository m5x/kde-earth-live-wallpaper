// SPDX-License-Identifier: MIT
//
// The path of the International Space Station, vertex stage: a ribbon of constant width on the screen
// along the station's way over the turning Earth, from 45 minutes back to 95 minutes ahead. The ribbon's
// fragments (shaders/isspath.frag) draw the line box-filtered, fade it at the globe's limb and hide it
// behind the globe. See docs/renderer.md "The space station's marker, label and path".
//
// Mesh: a GridMesh of resolution (N, 1). qt_MultiTexCoord0.x runs along the path (0 = the drawn start,
// 1 = its end), y = 0 and 1 are the ribbon's two sides. The mesh's positions are not used.
//
// Path: 32 points (iss.mjs pathPoints: Earth-fixed, Earth radii, evenly spaced in time) in the eight
// matrices p0 to p7 (iss.mjs pathMatrices): each column holds a point's x, y and z and its distance from
// the Earth's centre. The first and the last point lie beyond the drawn ends. Between two points the curve
// is the Catmull-Rom spline through them and their neighbours, put back on the radius interpolated between
// the two. Every point has a weight, 0 away from the vertex's place, so the curve is a sum of matrices times
// weights: a writable array read with a computed index would take scratch memory on AMD cards
// (docs/renderer.md "Shader variants").
//
// Position: the point's image in device pixels, moved by half the ribbon's width across the image of
// the path, as homogeneous coordinates with the depth as w. The rasteriser then clips a cell with one
// end behind the camera at the camera's plane, and vWorld and vAlong are interpolated along the path in
// space. vSide carries the distance from the line's centre times the depth, and the depth: their
// quotient is linear on the screen.
//
// The path's span and its colour and brightness (isspath.frag) are Earth Now's (https://github.com/
// Hensobo/earth-now, commit 3688d667ab5c31df7db08966ccb49c839b381006, web/iss.js lines 46–62, the
// orbit path), Copyright (c) 2026 Henning Sobota, MIT License; full text in LICENSE.
#version 440

layout(location = 0) in vec4 qt_Vertex;
layout(location = 1) in vec2 qt_MultiTexCoord0;

layout(location = 0) out vec3 vWorld;   // the point of the path, Earth radii
layout(location = 1) out float vAlong;  // its place along the path, 0 to 1
layout(location = 2) out vec2 vSide;    // distance from the line's centre in device px times the depth, and the depth

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    mat4 p0;              // the 32 points, see above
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

const float DRAWN = 29.0;   // the drawn parts between the points

// Adds a matrix's four points, the first of them number first, times their weights at the place x (point i
// stands at i): to q the spline's point and the radius, to dq the change of both with x.
void add(mat4 points, float first, float x, inout vec4 q, inout vec4 dq)
{
    vec4 v = x - first - vec4(0.0, 1.0, 2.0, 3.0);
    vec4 u = abs(v);
    vec4 side = sign(v);
    // 1 for the points less than one step away. Exactly one step is not near: at a point itself its
    // neighbours have no part in the radius.
    vec4 near = 1.0 - step(1.0, u);
    vec4 rest = max(2.0 - u, 0.0);
    vec4 spline = mix(0.5 * (1.0 - u) * rest * rest, 1.0 + u * u * (1.5 * u - 2.5), near);
    vec4 splineSlope = side * mix(rest * (1.5 * u - 2.0), u * (4.5 * u - 5.0), near);
    q += vec4((points * spline).xyz, (points * (near * (1.0 - u))).w);
    dq += vec4((points * splineSlope).xyz, -(points * (near * side)).w);
}

// The image of a vector from the camera: its place in the item in device px times the depth, and the
// depth. It is linear, so it also takes a change of the vector to the change of the image.
vec3 image(vec3 v)
{
    float depth = dot(v, camForward);
    vec2 plane = vec2(dot(v, camRight), dot(v, camUp));
    return vec3((plane - planeMap.xy * depth) / planeMap.zw * pixelSize, depth);
}

void main()
{
    float s = qt_MultiTexCoord0.x;
    float x = clamp(s, 0.0, 1.0) * DRAWN + 1.0;
    vec4 q = vec4(0.0);
    vec4 dq = vec4(0.0);
    add(p0, 0.0, x, q, dq);
    add(p1, 4.0, x, q, dq);
    add(p2, 8.0, x, q, dq);
    add(p3, 12.0, x, q, dq);
    add(p4, 16.0, x, q, dq);
    add(p5, 20.0, x, q, dq);
    add(p6, 24.0, x, q, dq);
    add(p7, 28.0, x, q, dq);

    // The path's point, the spline's put back on the radius, and its change with x.
    float shrink = inversesqrt(dot(q.xyz, q.xyz));
    vec3 up = q.xyz * shrink;
    vec3 w = up * q.w;
    vec3 dw = up * dq.w + (dq.xyz - up * dot(up, dq.xyz)) * shrink * q.w;
    vec3 p = image(w - camPos);
    vec3 dp = image(dw);

    // The direction of the path's image: the change of p.xy / p.z times the depth squared. It keeps its
    // sense where the path crosses the camera's plane.
    vec2 along = dp.xy * p.z - p.xy * dp.z;
    float l = length(along);
    vec2 across = l > 1e-11 ? vec2(-along.y, along.x) / l : vec2(0.0, 1.0);

    // Half the line's width plus one pixel for its filtered edge.
    float side = (qt_MultiTexCoord0.y * 2.0 - 1.0) * (halfWidth + 1.0);
    vWorld = w;
    vAlong = s;
    vSide = vec2(side * p.z, p.z);
    gl_Position = qt_Matrix * vec4((p.xy + across * side * p.z) / dpr, 0.0, p.z);
}
