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
// Path: 32 points (iss.mjs pathPoints: Earth-fixed, Earth radii, evenly spaced in time), 96 numbers in
// the six matrices p0 to p5, 16 each in the row order of Qt.matrix4x4. The first and the last point lie
// beyond the drawn ends. Between two points the curve is the Catmull-Rom spline through them and their
// neighbours, put back on the radius interpolated between the two.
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

const float DRAWN = 29.0;       // the drawn parts between the points
const float TANGENT = 0.0015;   // half of the step along the path that gives its image's direction

// The six matrices as one array. Choosing among them for each number with ?: makes the program so large
// that a software renderer needs seconds to compile it.
mat4 points[6];

// Number i of the 96: matrix i / 16, its row and column in Qt's order.
float number(int i)
{
    int m = i / 16;
    int k = i - m * 16;
    int row = k / 4;
    return points[m][k - row * 4][row];
}

vec3 point(int i)
{
    return vec3(number(i * 3), number(i * 3 + 1), number(i * 3 + 2));
}

// The point of the path at s (0 to 1, beyond them the ends).
vec3 curve(float s)
{
    float x = clamp(s, 0.0, 1.0) * DRAWN + 1.0;
    float i = min(floor(x), DRAWN);
    float t = x - i;
    int k = int(i);
    vec3 a = point(k - 1);
    vec3 b = point(k);
    vec3 c = point(k + 1);
    vec3 d = point(k + 2);
    vec3 q = b + 0.5 * t * (c - a + t * (2.0 * a - 5.0 * b + 4.0 * c - d + t * (3.0 * (b - c) + d - a)));
    return normalize(q) * mix(length(b), length(c), t);
}

// The image of a point: its place in the item in device px times the depth, and the depth.
vec3 image(vec3 w)
{
    vec3 v = w - camPos;
    float depth = dot(v, camForward);
    vec2 plane = vec2(dot(v, camRight), dot(v, camUp));
    return vec3((plane - planeMap.xy * depth) / planeMap.zw * pixelSize, depth);
}

void main()
{
    points[0] = p0;
    points[1] = p1;
    points[2] = p2;
    points[3] = p3;
    points[4] = p4;
    points[5] = p5;

    float s = qt_MultiTexCoord0.x;
    vec3 w = curve(s);
    vec3 p = image(w);
    vec3 a = image(curve(s - TANGENT));
    vec3 b = image(curve(s + TANGENT));

    // The direction of the path's image, b / b.z − a / a.z times both depths: it keeps its sense where
    // the path crosses the camera's plane.
    vec2 along = b.xy * a.z - a.xy * b.z;
    float l = length(along);
    vec2 across = l > 1e-12 ? vec2(-along.y, along.x) / l : vec2(0.0, 1.0);

    // Half the line's width plus one pixel for its filtered edge.
    float side = (qt_MultiTexCoord0.y * 2.0 - 1.0) * (halfWidth + 1.0);
    vWorld = w;
    vAlong = s;
    vSide = vec2(side * p.z, p.z);
    gl_Position = qt_Matrix * vec4((p.xy + across * side * p.z) / dpr, 0.0, p.z);
}
