// SPDX-License-Identifier: MIT
//
// The bodies other than the Earth: one fragment shader on a ShaderEffect sized to the body's
// screen rectangle, next to shaders/earth.frag. Per pixel it builds the view ray, intersects the
// unit sphere (the body, in its own radii) with the limb coverage of earth.frag, maps the hit
// point to the body's equirectangular map and lights it with upstream's body material. It draws
// the Moon of the night sky (SkyBodies.qml): the Earth in front of the Moon hides it along the
// same ray with the Earth's limb coverage, and the output is premultiplied, transparent outside
// the disc and drawn over what lies below. Later parts of the Planets and Moon milestone extend
// it (rings, halo, band flow, the Earth's shadow on the Moon). See docs/renderer.md "The Moon and
// the planets".
//
// Ported from Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006, web/index.html: planetMat, lines 523–604, with the
// Moon's values of moonMat, lines 1289–1292: rough 0.55 and the night-side ambient), Copyright
// (c) 2026 Henning Sobota, MIT License; full text in LICENSE.
//
// Frame: the body's own frame in the latLonToVec layout (y = north pole, longitude 0 → +x,
// longitude 90° east → −z), lengths in body radii. The camera and the Sun arrive as uniforms
// computed by skybodies.mjs skyMoon() (camera.mjs's conventions); the view ray of a pixel is
//     camForward + a·camRight + b·camUp,  (a, b) = planeMap.xy + qt_TexCoord0 · planeMap.zw.
//
// Colour: the map is sRGB-encoded and sampled as plain RGBA8; the texel is decoded to linear
// light, lit in linear light and encoded to sRGB.
#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec3 camPos;         // camera position, body radii, body frame
    vec3 camForward;     // unit view direction
    vec3 camRight;       // unit screen right
    vec3 camUp;          // unit screen up
    vec4 planeMap;       // tangent plane (a, b) at the item's top-left, and its extent
    float planePerPixel; // tangent-plane size of one device pixel
    vec3 sunDir;         // unit direction to the Sun, body frame
    vec2 mapTexSize;     // body map size in texels
    vec3 ambient;        // upstream's night-side ambient (linear)
    float rough;         // upstream's Minnaert exponent
    vec3 earthPos;       // the Earth's centre, body radii, body frame
    float earthRadius;   // the Earth's radius in body radii
};

layout(binding = 1) uniform sampler2D bodyMap;   // sRGB colour, equirectangular

const float PI = 3.14159265358979;

// --- Colour -------------------------------------------------------------------------

vec3 srgbToLinear(vec3 c)
{
    vec3 low = c / 12.92;
    vec3 high = pow((c + 0.055) / 1.055, vec3(2.4));
    return mix(high, low, vec3(lessThanEqual(c, vec3(0.04045))));
}

vec3 linearToSrgb(vec3 c)
{
    c = clamp(c, 0.0, 1.0);
    vec3 low = c * 12.92;
    vec3 high = 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055;
    return mix(high, low, vec3(lessThanEqual(c, vec3(0.0031308))));
}

// --- Map ----------------------------------------------------------------------------

// The equirectangular map coordinate of a unit normal: longitude 0 at u = 0.5, east to the
// right, north at the top.
vec2 sphereUv(vec3 N)
{
    return vec2(atan(-N.z, N.x) / (2.0 * PI) + 0.5, 0.5 - asin(clamp(N.y, -1.0, 1.0)) / PI);
}

// --- Main ---------------------------------------------------------------------------

void main()
{
    // View ray of this pixel.
    vec2 ab = planeMap.xy + qt_TexCoord0 * planeMap.zw;
    vec3 q = camForward + ab.x * camRight + ab.y * camUp;
    float qLen = length(q);
    vec3 d = q / qLen;

    // The body: closest approach to its centre and the limb coverage, as earth.frag.
    float tca = -dot(camPos, d);
    float m = sqrt(max(dot(camPos, camPos) - tca * tca, 0.0));
    float pixelAngle = planePerPixel / qLen;
    float coverage = tca > 0.0 ? clamp(0.5 + (1.0 - m) / (pixelAngle * tca), 0.0, 1.0) : 0.0;
    if (coverage <= 0.0) {
        fragColor = vec4(0.0);
        return;
    }

    // The hit point, or for a limb pixel whose ray misses the closest point of the sphere.
    vec3 P = m < 1.0 ? camPos + (tca - sqrt(1.0 - m * m)) * d : normalize(camPos + tca * d);
    float tBody = dot(P - camPos, d);

    // One tap with the level of detail of the pixel's footprint on the map: texels per
    // radian of the map times the footprint (distance × pixel angle / obliquity).
    float texelsPerRad = mapTexSize.x / (2.0 * PI);
    float lod = max(log2(pixelAngle * tBody / max(dot(-d, P), 0.05) * texelsPerRad), 0.0);
    vec2 uv = sphereUv(P);
    vec3 albedo = srgbToLinear(textureLod(bodyMap, vec2(fract(uv.x), clamp(uv.y, 0.0, 1.0)), lod).rgb);

    // Upstream's body light: Minnaert with rough, and the ambient on the night side.
    vec3 V = normalize(camPos - P);
    float mu0 = dot(P, sunDir), mu = max(dot(P, V), 0.0);
    float light = mu0 > 0.0 ? pow(mu0, rough) * pow(max(mu, 0.05), rough - 1.0) : 0.0;
    light = min(light * smoothstep(-0.02, 0.06, mu0) * 1.08, 1.4);
    vec3 color = albedo * (light + ambient * 2.5 * (1.0 - smoothstep(0.0, 0.2, mu0)));

    // The Earth in front of the body hides it: its limb coverage along this ray.
    vec3 toE = earthPos - camPos;
    float tE = dot(toE, d);
    float mE = sqrt(max(dot(toE, toE) - tE * tE, 0.0));
    float earthCov = tE > 0.0 && tE < tBody ? clamp(0.5 + (earthRadius - mE) / (pixelAngle * tE), 0.0, 1.0) : 0.0;

    // Premultiplied, over what lies below.
    float a = coverage * (1.0 - earthCov);
    fragColor = vec4(linearToSrgb(color) * a, a) * qt_Opacity;
}
