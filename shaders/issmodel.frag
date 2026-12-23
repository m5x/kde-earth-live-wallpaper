// SPDX-License-Identifier: MIT
//
// The International Space Station's model, fragment stage: lights one sample point of the mesh placed by
// shaders/issmodel.vert, matt, with the four lights of iss.mjs stationLight: the Sun, a little from
// everywhere, the light the Earth throws up from below and a soft one from the camera's side. Without
// shadows of the station on itself. The output is opaque and sRGB-encoded.
//
// The lights and their colours are Earth Now's (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006, web/iss.js lines 64–73 and pose), Copyright (c) 2026 Henning
// Sobota, MIT License; full text in LICENSE. Deviations: matt instead of physically based materials,
// and the colours of the three weak lights are their sRGB values used as linear ones, which is brighter.
// Both stages declare the same uniform block; see shaders/issmodel.vert.
#version 440

layout(location = 0) centroid in vec3 vNormal;
layout(location = 1) centroid in vec3 vColour;

layout(location = 0) out vec4 fragColor;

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

const vec3 SUN = vec3(1.0, 0.92, 0.81);
const vec3 EVERYWHERE = vec3(0.50, 0.56, 0.63);
const vec3 EARTH = vec3(0.44, 0.56, 0.75);
const vec3 CAMERA = vec3(0.73, 0.78, 0.90);

vec3 toSrgb(vec3 c)
{
    return mix(c * 12.92, 1.055 * pow(max(c, vec3(1e-5)), vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c));
}

void main()
{
    vec3 n = normalize(vNormal);
    vec3 lit = light.x * max(dot(n, sunDir), 0.0) * SUN + light.y * EVERYWHERE
        + light.z * (0.5 - 0.5 * n.y) * EARTH + light.w * max(dot(n, toCamera), 0.0) * CAMERA;
    fragColor = vec4(toSrgb(min(vColour * lit, vec3(1.0))), 1.0) * qt_Opacity;
}
