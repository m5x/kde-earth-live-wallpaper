// SPDX-License-Identifier: MIT
//
// The bodies other than the Earth: one fragment shader on a ShaderEffect sized to the body's
// screen rectangle, next to shaders/earth.frag. Per pixel it builds the view ray, intersects the
// unit sphere (the body, in its own radii) with the limb coverage of earth.frag, maps the hit
// point to the body's equirectangular map and lights it with upstream's body material. It draws
// the Moon of the night sky (SkyBodies.qml) and the Moon of the Earth & Moon view (EarthView.qml):
// the Earth in front of the Moon hides it along the same ray with the Earth's limb coverage, and
// the output is premultiplied, transparent outside the disc and drawn over what lies below. During
// a lunar eclipse the Earth's shadow darkens the Moon and a reddish glow lights the umbra, behind
// a uniform flag (lunarEclipseOn). Later parts of the Planets and Moon milestone extend it (rings,
// halo, band flow). See docs/renderer.md "The Moon and the planets" and "Lunar eclipses".
//
// Ported from Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006, web/index.html: planetMat, lines 523–604, with the
// Moon's values of moonMat, lines 1289–1292: rough 0.55 and the night-side ambient; the lunar
// eclipse's occult() and its shadowR block, lines 589–595), Copyright (c) 2026 Henning Sobota,
// MIT License; full text in LICENSE. Deviations in the eclipse term: the Earth's radius is
// enlarged by Danjon's rule, the Sun's radius and direction are those seen from the Moon
// (shadow.mjs), and the separation uses atan instead of acos.
//
// Frame: the body's own frame in the latLonToVec layout (y = north pole, longitude 0 → +x,
// longitude 90° east → −z), lengths in body radii. The camera and the Sun arrive as uniforms
// computed by skybodies.mjs skyMoon() (camera.mjs's conventions), the eclipse's geometry from
// shadow.mjs lunarShadowGeometry() in the same frame; the view ray of a pixel is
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
    float lunarEclipseOn;   // 1 while the Earth's shadow can darken the Moon (shadow.mjs penumbral), else 0
    vec3 shadowPos;         // the Earth's centre seen from the Moon's centre, body radii, body frame (shadow.mjs)
    vec3 shadowSunDir;      // unit direction to the Sun from the Moon's centre, body frame (shadow.mjs)
    float shadowRadius;     // the Earth's radius times Danjon's enlargement, body radii
    float shadowSunRadius;  // the Sun's angular radius seen from the Moon, rad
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

// --- The Earth's shadow on the Moon ---------------------------------------------------

// Upstream's occult(): the hidden fraction of a disc of angular radius as behind a disc of angular
// radius ab whose centres are sep apart (a smoothstep across the partial overlap).
float occult(float ab, float as, float sep)
{
    if (sep >= ab + as)
        return 0.0;
    float total = min(1.0, (ab * ab) / (as * as));
    float t = clamp((ab + as - sep) / max(ab + as - abs(ab - as), 1e-6), 0.0, 1.0);
    return total * t * t * (3.0 - 2.0 * t);
}

// Upstream's lunar-eclipse term at the surface point P (body radii) with the Sun's cosine mu0: how
// much of the Sun the Earth (enlarged by Danjon's rule) hides seen from P, and the reddish glow of
// the light the Earth's atmosphere bends into the umbra. The separation uses atan(|u × s|, u · s):
// float32 acos next to 1 steps by more than the Sun's radius.
float lunarShadow(vec3 P, float mu0, out vec3 glow)
{
    vec3 toE = shadowPos - P;
    float de = length(toE);
    vec3 u = toE / de;
    float sep = atan(length(cross(u, shadowSunDir)), dot(u, shadowSunDir));
    float hidden = occult(asin(clamp(shadowRadius / de, 0.0, 1.0)), shadowSunRadius, sep);
    glow = vec3(0.55, 0.16, 0.06) * smoothstep(0.85, 1.0, hidden) * max(mu0 + 0.15, 0.0) * 0.22;
    return hidden;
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
    vec3 night = ambient * 2.5 * (1.0 - smoothstep(0.0, 0.2, mu0));
    vec3 color = albedo * (light + night);

    // During a lunar eclipse (the flag), the Earth's shadow dims the sunlight and adds the glow;
    // with the flag off nothing of it runs and the colour stays as above.
    if (lunarEclipseOn > 0.5) {
        vec3 glow;
        float hidden = lunarShadow(P, mu0, glow);
        color = albedo * (light * (1.0 - hidden) + night + glow);
    }

    // The Earth in front of the body hides it: its limb coverage along this ray.
    vec3 toE = earthPos - camPos;
    float tE = dot(toE, d);
    float mE = sqrt(max(dot(toE, toE) - tE * tE, 0.0));
    float earthCov = tE > 0.0 && tE < tBody ? clamp(0.5 + (earthRadius - mE) / (pixelAngle * tE), 0.0, 1.0) : 0.0;

    // Premultiplied, over what lies below.
    float a = coverage * (1.0 - earthCov);
    fragColor = vec4(linearToSrgb(color) * a, a) * qt_Opacity;
}
