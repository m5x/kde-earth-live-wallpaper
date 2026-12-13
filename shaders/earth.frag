// SPDX-License-Identifier: MIT
//
// The globe and its atmosphere: one fragment shader on a ShaderEffect that covers the
// screen bounding box of the atmosphere shell. Per pixel it builds the view ray and
// intersects the unit sphere. A globe pixel maps the hit point to the equirectangular
// textures and shades it as upstream's Earth material does: the day map with sunlight and
// relief from the normal map, the sun glint on the oceans, the day/night transition and
// the twilight tint, the dark night side with the city lights from the night map, and the
// rim haze on the lit side. A ray that passes the Earth inside the shell of radius
// ATMOSPHERE_RADIUS gets the atmosphere glow, as upstream's atmosphere material does;
// rays outside the shell are black. Each texture is sampled only where it can change the
// result; glow-only and black pixels take no texture samples. Clouds and the eclipse
// shadow are neutral terms. See docs/renderer.md.
//
// Ported from Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006, web/index.html, the Earth material and the
// atmosphere material fragment shaders), Copyright (c) 2026 Henning Sobota, MIT License;
// full text in LICENSE.
//
// Frame: Earth-fixed, as astronomy.mjs latLonToVec (y = north pole, lon 0 → +x,
// lon +90° east → −z), unit sphere = the Earth. The camera arrives as uniforms computed by
// camera.mjs shaderUniforms(); the view ray of a pixel is
//     camForward + a·camRight + b·camUp,  (a, b) = planeMap.xy + qt_TexCoord0 · planeMap.zw.
//
// Colour: the day and night maps are sRGB-encoded and Qt Quick samples them as plain
// RGBA8, so the shader decodes each filtered texel to linear light, shades in linear light
// and encodes the result to sRGB, as upstream's sRGB textures and sRGB output do. The
// normal-specular map holds linear data and is used raw.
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
    vec2 nightTexSize;  // night map size in texels
    vec2 normalTexSize; // normal-specular map size in texels
};

layout(binding = 1) uniform sampler2D dayMap;             // sRGB colour
layout(binding = 2) uniform sampler2D nightMap;           // sRGB colour, city lights
layout(binding = 3) uniform sampler2D normalSpecularMap;  // linear: R, G = normal x, y; B = ocean

const float PI = 3.14159265358979;
const int MAX_TAPS = 4;      // anisotropic taps along the footprint's major axis
const float ISOTROPIC_RATIO = 1.25;  // footprints up to this anisotropy take one tap
const float MAX_LOD = 16.0;
// Outer radius of the atmosphere shell, Earth radii: upstream's ATMO, and camera.mjs
// ATMOSPHERE_RADIUS, which sizes the effect item to the shell.
const float ATMOSPHERE_RADIUS = 1.03;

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

// --- Neutral terms ------------------------------------------------------------------
// Neutral values; each names the upstream term it will carry. They read no textures and
// fold away at compile time.

// Cloud coverage at the surface point: upstream's cloudAt(cloudMap, vUv) · cloudAmt.
float cloudCover(vec2 uv) { return 0.0; }
// Cloud shadow: upstream's cloudAt(cloudMap, vUv + sunDir.xy · 0.0015) · cloudAmt.
float cloudShadow(vec2 uv) { return 0.0; }
// Solar eclipse: upstream's moonShadow(vPos).
float eclipse(vec3 P) { return 1.0; }

// --- Surface terms (upstream's Earth material) --------------------------------------

// Relief: N bent by the normal map's tangent-space x/y (ns.xy, encoded 0..1) on the
// sphere's tangent frame, relief amount 0.35.
vec3 reliefNormal(vec3 N, vec2 ns)
{
    vec3 T = normalize(vec3(-N.z, 0.0, N.x) + 1e-5);
    vec3 B = cross(N, T);
    vec2 nm = ns * 2.0 - 1.0;
    return normalize(N + 0.35 * (nm.x * T + nm.y * B));
}

// Sun glint on the oceans: Blinn-Phong, exponent 60, with the ocean mask; upstream uses
// the geometric normal N here, not the relief normal.
vec3 oceanGlint(vec3 N, vec3 V, float ocean, float dayAmt, float cloud)
{
    vec3 H = normalize(sunDir + V);
    float spec = pow(max(dot(N, H), 0.0), 60.0) * ocean * (1.0 - cloud);
    return vec3(1.0, 0.92, 0.78) * spec * 0.55 * dayAmt;
}

// City lights from the night map (linear light), dimmed under clouds. The night map holds
// faint terrain too; only texels whose weighted brightness passes 0.12..0.45 shine.
vec3 cityLights(vec3 night, float cloud)
{
    float nl = dot(night, vec3(0.3, 0.5, 0.2));
    return night * smoothstep(0.12, 0.45, nl) * vec3(1.0, 0.8, 0.5) * 2.2 * (1.0 - 0.75 * cloud);
}

// Atmospheric rim haze, only on the lit side: a Fresnel term towards the limb.
vec3 rimHaze(vec3 N, vec3 V, float sunN)
{
    float fres = pow(1.0 - max(dot(N, V), 0.0), 4.0);
    return vec3(0.30, 0.55, 1.0) * fres * 0.6 * smoothstep(-0.05, 0.4, sunN);
}

// --- Atmosphere glow (upstream's atmosphere material) -------------------------------

// The glow of the shell for the view ray d from camPos, whose closest approach to the
// centre lies tca along the ray: the deepest point of the ray above the surface sets the
// strength (cubic towards the shell's outer radius), the Sun's elevation there the colour
// (blue by day, warm at the terminator) and the brightness (dark at night). With the
// camera inside the shell, rays leaving the Earth (tca ≤ 0) do not glow.
vec3 atmosphereGlow(vec3 d, float tca)
{
    float t = max(tca, 0.0);
    vec3 closest = camPos + d * t;
    float h = (length(closest) - 1.0) / (ATMOSPHERE_RADIUS - 1.0);
    float glow = pow(clamp(1.0 - h, 0.0, 1.0), 3.0);
    glow *= smoothstep(0.0, 0.08, t);
    float s = dot(normalize(closest), sunDir);
    float lit = smoothstep(-0.2, 0.25, s);
    vec3 col = mix(vec3(1.0, 0.42, 0.18), vec3(0.32, 0.6, 1.0), smoothstep(-0.06, 0.18, s));
    return col * glow * lit * 1.5;
}

// --- Texture sampling ---------------------------------------------------------------

// A texture at uv, filtered over the pixel footprint given by the texture-coordinate
// derivatives along the two device-pixel axes (duvX, duvY, already capped towards the
// poles, see main()). texSize is the texture's size in texels; srgb decodes each tap from
// sRGB to linear light before averaging (colour maps), otherwise taps are averaged raw
// (data maps). The LOD is explicit (no implicit derivatives, so no seam at the ±180°
// meridian); 1 to MAX_TAPS taps along the footprint's major axis approximate anisotropic
// filtering. A footprint up to ISOTROPIC_RATIO : 1 takes a single tap. textureLod with an
// explicit LOD is valid in non-uniform control flow, so callers sample only where the
// texture contributes.
vec3 sampleFootprint(sampler2D map, vec2 texSize, bool srgb, vec2 uv, vec2 duvX, vec2 duvY)
{
    vec2 gx = duvX * texSize, gy = duvY * texSize;   // texel-space footprint axes
    float lenX = length(gx), lenY = length(gy);
    float major = max(lenX, lenY);
    float minor = max(min(lenX, lenY), 1e-6);
    vec2 majorAxisUV = lenX >= lenY ? duvX : duvY;
    int n = int(clamp(ceil(major / minor - (ISOTROPIC_RATIO - 1.0)), 1.0, float(MAX_TAPS)));
    float lod = clamp(log2(max(major / float(n), minor)), 0.0, MAX_LOD);

    float vMin = 0.5 / texSize.y, vMax = 1.0 - vMin;
    vec3 sum = vec3(0.0);
    for (int i = 0; i < MAX_TAPS; ++i) {
        if (i >= n)
            break;
        vec2 tap = uv + ((float(i) + 0.5) / float(n) - 0.5) * majorAxisUV;
        tap = vec2(fract(tap.x), clamp(tap.y, vMin, vMax));
        vec3 texel = textureLod(map, tap, lod).rgb;
        sum += srgb ? srgbToLinear(texel) : texel;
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

    // Black, without texture samples: rays pointing away from the Earth (also from inside
    // the shell, where upstream's glow is zero at tca ≤ 0) and rays passing outside the
    // shell.
    if (tca <= 0.0 || (coverage <= 0.0 && m >= ATMOSPHERE_RADIUS)) {
        fragColor = vec4(0.0, 0.0, 0.0, 1.0) * qt_Opacity;
        return;
    }

    // Upstream draws the glow on the shell's back faces, additively and depth-tested
    // behind the opaque Earth, so it shows only where the ray misses the Earth: glow-only
    // pixels take no texture samples, and limb pixels mix it with the Earth by coverage.
    vec3 glow = coverage < 1.0 ? atmosphereGlow(d, tca) : vec3(0.0);
    if (coverage <= 0.0) {
        fragColor = vec4(linearToSrgb(glow), 1.0) * qt_Opacity;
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

    // Poles: equirectangular rows repeat the same ground 1/cos(lat) times more often than
    // at the equator, so the texel footprint along u grows without bound towards a pole.
    // Up to MAX_TAPS times the ground footprint (|lat| up to acos(1/MAX_TAPS), about
    // 75.5°) the u footprint is taken in texels; further poleward it is capped at MAX_TAPS
    // times the ground footprint, treating the extra stretch as repetition. Without the
    // cap the isotropic mip level would follow the unbounded u footprint and blur v too,
    // leaving a smeared spot at the pole. The same footprint serves every texture.
    vec2 uScale = vec2(min(1.0, float(MAX_TAPS) * rho), 1.0);
    duvX *= uScale;
    duvY *= uScale;

    // Shading: upstream's Earth fragment shader in its order.
    vec3 V = normalize(camPos - P);
    float sunN = dot(N, sunDir);

    // Day/night transition with a soft twilight zone. smoothstep is exactly 0 and 1
    // outside its edges, so the branches below that skip a texture are exact.
    float dayAmt = smoothstep(-0.06, 0.14, sunN);
    float twilight = smoothstep(-0.18, 0.0, sunN) * (1.0 - smoothstep(0.0, 0.22, sunN));

    // Every globe pixel shows the day map (lit, or at 1.2 % on the night side). The
    // normal-specular map matters only where dayAmt > 0: where dayAmt is 0 the lit colour
    // is replaced by the night colour and the glint is scaled by dayAmt. The night map
    // matters only where dayAmt < 1: the lights are scaled by 1 − dayAmt.
    vec3 dayLinear = sampleFootprint(dayMap, dayTexSize, true, uv, duvX, duvY);
    vec3 Nb = N;
    float ocean = 0.0;
    if (dayAmt > 0.0) {
        vec3 ns = sampleFootprint(normalSpecularMap, normalTexSize, false, uv, duvX, duvY);
        Nb = reliefNormal(N, ns.xy);
        ocean = ns.z;
    }
    vec3 night = vec3(0.0);
    if (dayAmt < 1.0)
        night = sampleFootprint(nightMap, nightTexSize, true, uv, duvX, duvY);

    float lit = dot(Nb, sunDir);
    vec3 day = pow(dayLinear, vec3(1.12)) * 0.92;
    float cloud = cloudCover(uv);
    float shadow = cloudShadow(uv);
    float ecl = eclipse(P);
    vec3 color = day * (0.04 + 0.95 * max(lit, 0.0)) * (1.0 - 0.35 * shadow) * ecl;
    color += oceanGlint(N, V, ocean, dayAmt, cloud) * ecl;

    // Twilight tint.
    color = mix(color, color * vec3(1.25, 0.75, 0.5) + vec3(0.06, 0.02, 0.0), twilight * 0.6);

    // Night side: the day map at 1.2 % and the city lights.
    color = mix(color, day * 0.012, 1.0 - dayAmt);
    color += cityLights(night, cloud) * (1.0 - dayAmt);

    color += rimHaze(N, V, sunN);

    // Limb coverage: the Earth over the glow (black outside the shell), then sRGB encoding.
    fragColor = vec4(linearToSrgb(color * coverage + glow * (1.0 - coverage)), 1.0) * qt_Opacity;
}
