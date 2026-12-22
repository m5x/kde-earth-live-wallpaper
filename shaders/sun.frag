// SPDX-License-Identifier: MIT
//
// The Sun shown instead of the Earth: one fragment shader on a ShaderEffect sized to the screen
// rectangle of the corona's bounding sphere (3.2 solar radii), next to shaders/earth.frag and
// shaders/body.frag. Per pixel it builds the view ray and takes its closest approach to the Sun's
// centre, written in the camera's right and up axes (vP, solar radii): the picture is a disc that
// faces the camera from every side, as upstream's camera-facing quad. Inside the disc (|vP| < 1) it
// draws upstream's limb darkening with the moving granulation, or, behind a uniform flag (hasImage),
// a picture of the Sun's disc read from sunImage in the same pass, never below the disc's last texel
// row (imageMaxV); outside it the corona with its faint rays, out to 3.2 solar radii. The output is
// premultiplied: the disc covers what lies below (the night sky), the corona is blended over it with
// upstream's alpha. See docs/renderer.md "The Sun".
//
// Ported from Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006, web/index.html: sunMat, lines 1443–1490, with its hash
// and noise), Copyright (c) 2026 Henning Sobota, MIT License; full text in LICENSE. Deviations:
// upstream turns a quad towards the camera and draws it after the stars with alpha blending; here
// the quad is the view ray's closest approach in one item over the corona's bounding box, and the
// colour is encoded to sRGB before the blend, as three.js does (its colorspace_fragment).
//
// Frame: camera.mjs's conventions, lengths in solar radii (the Sun's centre at the origin). The
// camera arrives as uniforms computed by camera.mjs shaderUniforms(); the view ray of a pixel is
//     camForward + a·camRight + b·camUp,  (a, b) = planeMap.xy + qt_TexCoord0 · planeMap.zw.
//
// Precision: the granulation's phase is up to 1e5 s and the hash's sin() takes arguments up to
// about 1e5; both need highp, which every compiled target has (docs/renderer.md "Shader variants").
//
// Colour: the procedural colours are linear (upstream's) and encoded to sRGB once; the picture of
// the disc is sRGB-encoded, sampled as plain RGBA8 and decoded to linear light first.
#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec3 camPos;         // camera position, solar radii, the Sun's centre at the origin
    vec3 camForward;     // unit view direction
    vec3 camRight;       // unit screen right
    vec3 camUp;          // unit screen up
    vec4 planeMap;       // tangent plane (a, b) at the item's top-left, and its extent
    float planePerPixel; // tangent-plane size of one device pixel
    float phase;         // granulation phase, simulated seconds (bodylook.mjs sunPhase)
    float hasImage;      // 1: the disc is read from sunImage; 0: the procedural disc
    vec2 imageCenter;    // the disc's centre in the picture, uv
    float imageRadius;   // the disc's radius in the picture, uv
    float imageMaxV;     // the largest v sampled: the centre of the disc's last texel row
    float imageShare;    // the share of sunImage's height the picture fills from the top (v is the picture's)
};

// A picture of the Sun's disc (sRGB colour); bound to Qt's empty texture while none is shown.
layout(binding = 1) uniform sampler2D sunImage;

// The corona's extent, solar radii (upstream's SUN_EXTENT).
const float SUN_EXTENT = 3.2;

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

// --- Upstream's value noise -----------------------------------------------------------

float hash(vec2 p)
{
    return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float noise(vec2 p)
{
    vec2 i = floor(p);
    vec2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

// --- The disc ---------------------------------------------------------------------------

// The disc's linear colour at vP (|vP| < 1), mu = sqrt(1 − |vP|²) and the limb darkening limb: the
// picture of the disc while one is shown (upstream's SDO branch), otherwise upstream's procedural
// disc, which samples no texture.
vec3 discColour(vec2 vP, float mu, float limb)
{
    if (hasImage > 0.5) {
        vec2 uv = imageCenter + vec2(vP.x, -vP.y) * imageRadius;
        // Never below the disc's last texel row (sunimage.mjs maxV): bilinear filtering then cannot
        // reach the rows under the disc, where SDO burns its caption (rows 995–1005 of the 1024² image,
        // below a disc ending at row 994).
        uv.y = min(uv.y, imageMaxV) * imageShare;
        return srgbToLinear(textureLod(sunImage, uv, 0.0).rgb) * 1.08;
    }
    vec2 q = vP / max(mu, 0.15) * 60.0;
    float gran = noise(q + phase * 0.02) * 0.6 + noise(q * 2.1 - phase * 0.015) * 0.4;
    // Linear colours: yellow-white at the centre, deep orange at the limb.
    return mix(vec3(0.62, 0.09, 0.004), vec3(1.0, 0.66, 0.24), pow(limb, 0.75)) * (0.93 + 0.12 * gran);
}

void main()
{
    vec2 ab = planeMap.xy + qt_TexCoord0 * planeMap.zw;
    vec3 d = normalize(camForward + ab.x * camRight + ab.y * camUp);
    // The ray's closest approach to the centre (behind the camera: the camera's own position).
    float tca = -dot(camPos, d);
    vec3 closest = camPos + d * max(tca, 0.0);
    vec2 vP = vec2(dot(closest, camRight), dot(closest, camUp));
    float r = length(vP);

    vec3 col;
    float a = 1.0;
    if (r < 1.0) {
        float mu = sqrt(1.0 - r * r);
        float limb = 1.0 - 0.78 * (1.0 - mu) - 0.12 * (1.0 - mu) * (1.0 - mu);
        col = discColour(vP, mu, limb);
    } else {
        // The corona: a soft glow with faint rays.
        float ang = atan(vP.y, vP.x);
        float streak = 0.55 + 0.45 * noise(vec2(ang * 7.0, 1.0)) * noise(vec2(ang * 23.0, 3.0));
        float glow = exp(-(r - 1.0) * 9.0) * 0.45 + exp(-(r - 1.0) * 2.2) * 0.13 * streak;
        col = vec3(1.0, 0.45, 0.14) * glow;
        a = clamp(glow * 1.4, 0.0, 1.0) * (1.0 - smoothstep(SUN_EXTENT * 0.75, SUN_EXTENT, r));
    }
    // Upstream's sRGB colour with its alpha over what lies below, premultiplied.
    fragColor = vec4(linearToSrgb(col) * a, a) * qt_Opacity;
}
