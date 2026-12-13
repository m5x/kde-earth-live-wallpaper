// SPDX-License-Identifier: MIT
//
// The globe: one fragment shader on a ShaderEffect that covers the globe's screen
// bounding box. Per pixel it builds the view ray, intersects the unit sphere, maps the
// hit point to the equirectangular day map and shades it with sunlight, the day/night
// transition, the twilight tint and the dark night side. Pixels that miss the sphere are
// black and take no texture samples. See docs/renderer.md.
//
// Ported from Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006, web/index.html, Earth material fragment
// shader), Copyright (c) 2026 Henning Sobota, MIT License; full text in LICENSE.
//
// Frame: Earth-fixed, as astronomy.mjs latLonToVec (y = north pole, lon 0 → +x,
// lon +90° east → −z), unit sphere = the Earth. The camera arrives as uniforms computed by
// camera.mjs shaderUniforms(); the view ray of a pixel is
//     camForward + a·camRight + b·camUp,  (a, b) = planeMap.xy + qt_TexCoord0 · planeMap.zw.
//
// Colour: the day map is sRGB-encoded and Qt Quick samples it as plain RGBA8, so the
// shader decodes each filtered texel to linear light, shades in linear light and encodes
// the result to sRGB, as upstream's sRGB textures and sRGB output do.
#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec3 camPos;        // camera position, Earth radii
    vec3 camForward;    // unit view direction
    vec3 camRight;      // unit screen right
    vec3 camUp;         // unit screen up
    vec4 planeMap;      // tangent plane (a, b) at the item's top-left, and its extent
    float planePerPixel; // tangent-plane size of one device pixel
    vec3 sunDir;        // unit direction to the Sun
    vec2 dayTexSize;    // day map size in texels
};

layout(binding = 1) uniform sampler2D dayMap;

const float PI = 3.14159265358979;
const int MAX_TAPS = 4;      // anisotropic taps along the footprint's major axis
const float ISOTROPIC_RATIO = 1.25;  // footprints up to this anisotropy take one tap
const float MAX_LOD = 16.0;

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

// --- Extension points ---------------------------------------------------------------
// Neutral values; each names the upstream term it will carry. They read no textures and
// fold away at compile time.

// Relief: upstream bends N with the normal map's tangent x/y (reliefAmt 0.35).
vec3 surfaceNormal(vec3 N) { return N; }
// Cloud coverage at the surface point: upstream's cloudAt(cloudMap, vUv) · cloudAmt.
float cloudCover(vec2 uv) { return 0.0; }
// Cloud shadow: upstream's cloudAt(cloudMap, vUv + sunDir.xy · 0.0015) · cloudAmt.
float cloudShadow(vec2 uv) { return 0.0; }
// Solar eclipse: upstream's moonShadow(vPos).
float eclipse(vec3 P) { return 1.0; }
// Ocean sun glint: upstream's Blinn-Phong term with the specular (ocean) mask.
vec3 specular(vec3 N, vec3 V, vec2 uv, float dayAmt, float cloud) { return vec3(0.0); }
// City lights: upstream's night map term, dimmed under clouds.
vec3 nightLights(vec2 uv, float cloud) { return vec3(0.0); }
// Atmospheric rim haze on the lit side: upstream's Fresnel term (atmosphere work).
vec3 atmosphereHaze(vec3 N, vec3 V, float sunN) { return vec3(0.0); }

// --- Day map sampling ---------------------------------------------------------------

// The day map at uv in linear light, filtered over the pixel footprint given by the
// texture-coordinate derivatives along the two device-pixel axes (duvX, duvY). The LOD is
// explicit (no implicit derivatives, so no seam at the ±180° meridian); 1 to MAX_TAPS
// taps along the footprint's major axis approximate anisotropic filtering. A footprint
// up to ISOTROPIC_RATIO : 1 takes a single tap.
//
// Poles: equirectangular rows repeat the same ground 1/cos(lat) times more often than at
// the equator, so the texel footprint along u grows without bound towards a pole. Up to
// MAX_TAPS times the ground footprint (|lat| up to acos(1/MAX_TAPS), about 75.5°) the u
// footprint is taken in texels; further poleward it is capped at MAX_TAPS times the ground
// footprint, treating the extra stretch as repetition. Without the cap the isotropic mip
// level would follow the unbounded u footprint and blur v too, leaving a smeared spot at
// the pole.
vec3 sampleDay(vec2 uv, vec2 duvX, vec2 duvY, float cosLat)
{
    vec2 uScale = vec2(min(1.0, float(MAX_TAPS) * cosLat), 1.0);
    duvX *= uScale;
    duvY *= uScale;
    vec2 gx = duvX * dayTexSize, gy = duvY * dayTexSize;   // texel-space footprint axes
    float lenX = length(gx), lenY = length(gy);
    float major = max(lenX, lenY);
    float minor = max(min(lenX, lenY), 1e-6);
    vec2 majorAxisUV = lenX >= lenY ? duvX : duvY;
    int n = int(clamp(ceil(major / minor - (ISOTROPIC_RATIO - 1.0)), 1.0, float(MAX_TAPS)));
    float lod = clamp(log2(max(major / float(n), minor)), 0.0, MAX_LOD);

    float vMin = 0.5 / dayTexSize.y, vMax = 1.0 - vMin;
    vec3 sum = vec3(0.0);
    for (int i = 0; i < MAX_TAPS; ++i) {
        if (i >= n)
            break;
        vec2 tap = uv + ((float(i) + 0.5) / float(n) - 0.5) * majorAxisUV;
        tap = vec2(fract(tap.x), clamp(tap.y, vMin, vMax));
        sum += srgbToLinear(textureLod(dayMap, tap, lod).rgb);
    }
    return sum / float(n);
}

void main()
{
    // View ray of this pixel.
    vec2 ab = planeMap.xy + qt_TexCoord0 * planeMap.zw;
    vec3 q = camForward + ab.x * camRight + ab.y * camUp;
    float qLen = length(q);
    vec3 d = q / qLen;

    // Closest approach to the Earth's centre: tca along the ray, m from the centre.
    float tca = -dot(camPos, d);
    float m = sqrt(max(dot(camPos, camPos) - tca * tca, 0.0));

    // Analytic limb antialiasing: the ray's angular distance from the limb in pixels.
    float pixelAngle = planePerPixel / qLen;
    float coverage = tca > 0.0 ? clamp(0.5 + (1.0 - m) / (pixelAngle * tca), 0.0, 1.0) : 0.0;
    if (coverage <= 0.0) {
        fragColor = vec4(0.0, 0.0, 0.0, 1.0) * qt_Opacity;
        return;
    }

    // Surface point: the ray's hit, or for limb pixels that pass just outside, the
    // sphere point closest to the ray.
    vec3 P;
    float t;
    if (m < 1.0) {
        t = tca - sqrt(1.0 - m * m);
        P = camPos + t * d;
    } else {
        t = tca;
        P = normalize(camPos + tca * d);
    }
    vec3 N = normalize(P);

    // Equirectangular coordinate, upstream's sphere UVs with Qt's top-left texture origin:
    // u = lon / 2π + 0.5 (lon −180° → 0, lon 0 → 0.5), v = 0.5 − lat / π (north at the top).
    float lat = asin(clamp(N.y, -1.0, 1.0));
    float lon = atan(-N.z, N.x);
    vec2 uv = vec2(lon / (2.0 * PI) + 0.5, 0.5 - lat / PI);

    // Analytic ray differentials per device pixel, carried to the surface and to (u, v).
    float dDotN = min(dot(d, N), -1e-4);
    vec3 dqX = planePerPixel * camRight;
    vec3 dqY = -planePerPixel * camUp;
    vec3 ddX = (dqX - d * dot(d, dqX)) / qLen;
    vec3 ddY = (dqY - d * dot(d, dqY)) / qLen;
    vec3 dPX = t * ddX - (t * dot(ddX, N) / dDotN) * d;
    vec3 dPY = t * ddY - (t * dot(ddY, N) / dDotN) * d;
    float rho2 = max(N.x * N.x + N.z * N.z, 1e-8);
    float rho = sqrt(rho2);
    // lon = atan(−z, x): dlon = (z·dx − x·dz) / (x² + z²); lat = asin(y): dlat = dy / ρ.
    vec2 duvX = vec2((N.z * dPX.x - N.x * dPX.z) / rho2 / (2.0 * PI), -dPX.y / rho / PI);
    vec2 duvY = vec2((N.z * dPY.x - N.x * dPY.z) / rho2 / (2.0 * PI), -dPY.y / rho / PI);

    vec3 dayLinear = sampleDay(uv, duvX, duvY, rho);

    // Shading: upstream's Earth fragment shader in its order.
    vec3 V = normalize(camPos - P);
    float sunN = dot(N, sunDir);
    float lit = dot(surfaceNormal(N), sunDir);

    // Day/night transition with a soft twilight zone.
    float dayAmt = smoothstep(-0.06, 0.14, sunN);
    float twilight = smoothstep(-0.18, 0.0, sunN) * (1.0 - smoothstep(0.0, 0.22, sunN));

    vec3 day = pow(dayLinear, vec3(1.12)) * 0.92;
    float cloud = cloudCover(uv);
    float shadow = cloudShadow(uv);
    float ecl = eclipse(P);
    vec3 color = day * (0.04 + 0.95 * max(lit, 0.0)) * (1.0 - 0.35 * shadow) * ecl;
    color += specular(N, V, uv, dayAmt, cloud) * ecl;

    // Twilight tint.
    color = mix(color, color * vec3(1.25, 0.75, 0.5) + vec3(0.06, 0.02, 0.0), twilight * 0.6);

    // Night side.
    color = mix(color, day * 0.012, 1.0 - dayAmt);
    color += nightLights(uv, cloud) * (1.0 - dayAmt);

    color += atmosphereHaze(N, V, sunN);

    // Limb coverage over the black background, then sRGB encoding.
    fragColor = vec4(linearToSrgb(color * coverage), 1.0) * qt_Opacity;
}
