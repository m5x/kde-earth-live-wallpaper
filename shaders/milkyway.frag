// SPDX-License-Identifier: MIT
//
// The Milky Way of the night sky: one fragment shader on a ShaderEffect over the whole view
// that adds the light of the Milky Way map (package/contents/textures/milkyway.ktx) to what
// lies below. The item lies under the star items, so the stars add onto it. See
// docs/renderer.md "Milky Way".
//
// Per pixel: the view ray, as shaders/earth.frag builds it,
//     camForward + a·camRight + b·camUp,  (a, b) = planeMap.xy + qt_TexCoord0 · planeMap.zw;
// the Earth's coverage of the pixel, exactly as earth.frag computes its limb coverage
// (docs/renderer.md "Per-pixel work", step 2) and the stars use it; a pixel the Earth covers
// fully adds nothing and takes no texture sample. The Earth-fixed ray is turned into its
// J2000.0 sky direction by the transpose of skyToEarth (sky.mjs skyMatrix: precession to the
// date, then the rotation by −GMST), the same matrix that places the stars. The map is
// equirectangular in the J2000.0 mean equator and equinox: u = RA / 360° (RA growing to the
// right), v = 0.5 − Dec / 180° (north at the top); u is wrapped with fract() because the
// ShaderEffect's texture is clamped to its edges. One textureLod per pixel, at level 0 (the
// compressed map has no mipmaps).
//
// Colour: the texels are sRGB-encoded linear colour divided by mapScale
// (data/sky-tables.mjs MILKY_WAY_SCALE). The linear light added is
//     texel · mapScale · strength · (1 − coverage),
// with strength = 0.085 · deep (sky.mjs exposure().milkyWayStrength). The output is encoded
// to sRGB with alpha 0, so the item's premultiplied blending adds it to the pixel below.
//
// The map's look and the strength rule are ported from Earth Now
// (https://github.com/Hensobo/earth-now, commit 3688d667ab5c31df7db08966ccb49c839b381006,
// web/index.html, the Milky Way material and updateStars), Copyright (c) 2026 Henning Sobota,
// MIT License; full text in LICENSE.
#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    mat4 skyToEarth;     // J2000.0 sky vector → Earth-fixed direction (rotation, w = 0)
    vec3 camPos;         // camera position, Earth radii
    vec3 camForward;     // unit view direction
    vec3 camRight;       // unit screen right
    vec3 camUp;          // unit screen up
    vec4 planeMap;       // tangent plane (a, b) at the item's top-left, and its extent
    float planePerPixel; // tangent-plane size of one device pixel
    float strength;      // upstream's Milky Way strength, 0.085 · deep
    float mapScale;      // linear value of a full texel (MILKY_WAY_SCALE)
};

layout(binding = 1) uniform sampler2D milkyMap;  // sRGB-encoded, BC1, no mipmaps

const float PI = 3.14159265358979;

vec3 srgbToLinear(vec3 c)
{
    vec3 low = c / 12.92;
    vec3 high = pow((c + 0.055) / 1.055, vec3(2.4));
    return mix(high, low, vec3(lessThanEqual(c, vec3(0.04045))));
}

// Linear light to sRGB, clamped to [0, 1].
vec3 encodeSrgb(vec3 c)
{
    c = clamp(c, 0.0, 1.0);
    return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c));
}

void main()
{
    // The view ray through the pixel centre and the Earth's coverage of the pixel.
    vec3 q = camForward + (planeMap.x + qt_TexCoord0.x * planeMap.z) * camRight
        + (planeMap.y + qt_TexCoord0.y * planeMap.w) * camUp;
    float qLen = length(q);
    vec3 d = q / qLen;
    float tca = -dot(camPos, d);
    float m = sqrt(max(dot(camPos, camPos) - tca * tca, 0.0));
    float pixelAngle = planePerPixel / qLen;
    float coverage = tca > 0.0 ? clamp(0.5 + (1.0 - m) / (pixelAngle * tca), 0.0, 1.0) : 0.0;
    if (coverage >= 1.0) {
        fragColor = vec4(0.0);
        return;
    }

    // The J2000.0 sky direction (the transpose of skyToEarth applied to d) and its map texel.
    vec3 s = (vec4(d, 0.0) * skyToEarth).xyz;
    float ra = atan(-s.z, s.x);
    float dec = asin(clamp(s.y, -1.0, 1.0));
    vec2 uv = vec2(fract(ra / (2.0 * PI)), 0.5 - dec / PI);
    vec3 texel = textureLod(milkyMap, uv, 0.0).rgb;

    fragColor = vec4(encodeSrgb(srgbToLinear(texel) * mapScale * strength * (1.0 - coverage)), 0.0) * qt_Opacity;
}
