// SPDX-License-Identifier: MIT
//
// The International Space Station's model, vertex stage: places the triangles of the model's table
// (package/contents/textures/iss-model.png) with the arrays turned to the Sun and the camera of an ISS
// view, and writes their depth, so that one opaque item sorts its own triangles. The fragments are lit by
// shaders/issmodel.frag. See docs/renderer.md "The space station's model".
//
// Mesh: a GridMesh of resolution (3·N − 1, 1) for N triangles; every 3 vertex columns belong to one
// triangle. Column 0 collapses onto corner 0, column 1 holds corners 1 (top) and 2 (bottom), column 2
// collapses onto corner 2, so the cells between two triangles have no area. A corner is read from the
// table in this stage (4 nearest-filtered texel fetches): x, y and z as 16 bits over ±coordinateRange,
// the octahedral normal, the joint times 20 and the sRGB colour (data/iss-model.mjs).
//
// Joints: 0 stands still, 1 and 6 are the outer trusses (alphaTurn), 2 to 5 and 7 to 10 the wings (wing0
// to wing7), iss.mjs jointMatrices.
//
// The normal and the colour are interpolated at the centroid of the samples a triangle covers: at the
// pixel's centre, which a triangle that covers only some of them may not reach, they would run past the
// corners' values and tint the edges.
//
// Depth: the distance along the view direction, from the near side of the model's sphere (0) to its far
// side (1). Qt Quick's matrix scales z into the item's own slice of the depth range, in which 0 is its
// front end for an opaque item, and Qt Quick draws opaque items with depth test and depth write.
#version 440

layout(location = 0) in vec4 qt_Vertex;
layout(location = 1) in vec2 qt_MultiTexCoord0;

layout(location = 0) centroid out vec3 vNormal;  // model frame
layout(location = 1) centroid out vec3 vColour;  // linear light

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    mat4 alphaTurn;        // the joints' turns
    mat4 wing0;
    mat4 wing1;
    mat4 wing2;
    mat4 wing3;
    mat4 wing4;
    mat4 wing5;
    mat4 wing6;
    mat4 wing7;
    vec3 eye;              // the camera, metres of the model frame
    vec3 camForward;       // unit view direction
    vec3 camRight;         // unit screen right
    vec3 camUp;            // unit screen up
    vec2 centre;           // the picture's centre, item px
    float focal;           // item px per unit of the tangent plane
    float radius;          // of the model's sphere, metres
    vec2 tableSize;        // the table, texels
    float trianglesPerRow; // triangles in a row of the table
    float coordinateRange; // the table's coordinates lie within ± this, metres
    float triangles;       // N
    vec3 sunDir;           // unit direction to the Sun, model frame
    vec3 toCamera;         // unit direction to the camera, model frame
    vec4 light;            // strength of the light: the Sun, everywhere, the Earth below, the camera's side
};

layout(binding = 1) uniform sampler2D table;

// The bytes of a texel of the table.
vec3 bytesAt(float x, float row)
{
    return floor(textureLod(table, vec2((x + 0.5) / tableSize.x, (row + 0.5) / tableSize.y), 0.0).rgb * 255.0 + 0.5);
}

vec3 toLinear(vec3 c)
{
    return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
}

void main()
{
    float column = floor(qt_MultiTexCoord0.x * (3.0 * triangles - 1.0) + 0.5);
    float triangle = floor(column / 3.0);
    float inTriangle = column - 3.0 * triangle;
    float corner = inTriangle < 0.5 ? 0.0 : (inTriangle < 1.5 && qt_MultiTexCoord0.y < 0.5 ? 1.0 : 2.0);

    // The corner's four texels.
    float row = floor(triangle / trianglesPerRow);
    float x0 = (triangle - row * trianglesPerRow) * 12.0 + corner * 4.0;
    vec3 a = bytesAt(x0, row);
    vec3 b = bytesAt(x0 + 1.0, row);
    vec3 c = bytesAt(x0 + 2.0, row);
    vec3 d = bytesAt(x0 + 3.0, row);
    vec3 p = vec3(a.r * 256.0 + a.g, a.b * 256.0 + b.r, b.g * 256.0 + b.b) / 65535.0 * 2.0 * coordinateRange - coordinateRange;
    vec2 e = c.rg / 255.0 * 2.0 - 1.0;
    vec3 n = vec3(e, 1.0 - abs(e.x) - abs(e.y));
    if (n.z < 0.0)
        n.xy = (1.0 - abs(n.yx)) * vec2(n.x < 0.0 ? -1.0 : 1.0, n.y < 0.0 ? -1.0 : 1.0);
    n = normalize(n);

    float joint = floor(c.b / 20.0 + 0.5);
    if (joint > 0.5) {
        mat4 turn = joint < 1.5 || (joint > 5.5 && joint < 6.5) ? alphaTurn
            : joint < 2.5 ? wing0 : joint < 3.5 ? wing1 : joint < 4.5 ? wing2 : joint < 5.5 ? wing3
            : joint < 7.5 ? wing4 : joint < 8.5 ? wing5 : joint < 9.5 ? wing6 : wing7;
        p = (turn * vec4(p, 1.0)).xyz;
        n = (turn * vec4(n, 0.0)).xyz;
    }

    vec3 v = p - eye;
    float z = dot(v, camForward);
    vec2 place = centre + vec2(dot(v, camRight), -dot(v, camUp)) / z * focal;
    float depth = clamp((z - length(eye) + radius) / (2.0 * radius), 0.0, 0.999);

    vNormal = n;
    vColour = toLinear(d / 255.0);
    gl_Position = qt_Matrix * vec4(place, depth, 1.0);
}
