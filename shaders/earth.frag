// SPDX-License-Identifier: MIT
//
// The globe, its clouds and its atmosphere: one fragment shader on a ShaderEffect that
// covers the screen bounding box of the atmosphere shell. Per pixel it builds the view ray
// and intersects the unit sphere. A globe pixel maps the hit point to the equirectangular
// textures and shades it as upstream's Earth material does: the day map with sunlight and
// relief from the normal map, the cloud shadows, the sun glint on the oceans (suppressed
// under clouds), the day/night transition and the twilight tint, the dark night side with
// the city lights from the night map (dimmed under clouds), and the rim haze on the lit
// side. The cloud shell of radius CLOUD_RADIUS, as upstream's cloud material draws it, is
// composited over the surface: white in sunlight, dark at night, warm at the terminator. A
// ray that passes the Earth inside the shell of radius ATMOSPHERE_RADIUS gets the
// atmosphere glow, as upstream's atmosphere material does; rays outside the shell are
// black. Each texture is sampled only where it can change the result; glow-only and black
// pixels take no texture samples. During a solar eclipse the Moon's shadow darkens the surface
// and the cloud shell (upstream's umbra and penumbra); outside one a uniform flag skips it.
// See docs/renderer.md.
//
// Ported from Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006, web/index.html, the Earth material with its
// cloud terms and its eclipse shadow (occult, moonShadow), the cloud material (cloudMat,
// cloudAt) and the atmosphere material fragment shaders), Copyright (c) 2026 Henning Sobota,
// MIT License; full text in LICENSE.
//
// Frame: Earth-fixed, as astronomy.mjs latLonToVec (y = north pole, lon 0 → +x,
// lon +90° east → −z), unit sphere = the Earth. The camera arrives as uniforms computed by
// camera.mjs shaderUniforms(); the view ray of a pixel is
//     camForward + a·camRight + b·camUp,  (a, b) = planeMap.xy + qt_TexCoord0 · planeMap.zw.
//
// Colour: the day map is sRGB-encoded and Qt Quick samples it as plain RGBA8, so the shader
// decodes each filtered tap to linear light, shades in linear light and encodes the result
// to sRGB, as upstream's sRGB textures and sRGB output do. The night map is stored in linear
// light (tools/build-textures.sh) and used raw, so Qt's mip chain and the GPU's filtering
// average linear light, as upstream's sRGB night texture does; sparse city lights at small
// globe sizes keep their light. The normal-specular map and the cloud map hold linear data
// and are used raw too. The cloud shell
// is blended over the encoded surface colour, as upstream's blending in its sRGB-encoded
// framebuffer does; the glow is added in linear light.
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
    float cloudsOn;     // 1 when a cloud map is bound (cloud mode live or bundled), else 0
    vec2 cloudTexSize;  // cloud map size in texels
    // The solar eclipse, from shadow.mjs eclipseUniforms for the scheduler's instant.
    vec3 moonPos;       // the Moon's centre, Earth-fixed, Earth equatorial radii
    vec3 sunPos;        // the Sun's centre, Earth-fixed, Earth equatorial radii
    float sunRadius;    // the Sun's angular radius at the Earth, rad
    float eclipseOn;    // 1 while a solar eclipse is in progress, else 0
    float eclipseCos;   // cos of the largest Sun–Moon separation that hides any sunlight
};

layout(binding = 1) uniform sampler2D dayMap;             // sRGB colour
layout(binding = 2) uniform sampler2D nightMap;           // linear light, city lights
layout(binding = 3) uniform sampler2D normalSpecularMap;  // linear: R, G = normal x, y; B = ocean
layout(binding = 4) uniform sampler2D cloudMap;           // linear: grey (R) = cloud coverage

const float PI = 3.14159265358979;
const int MAX_TAPS = 4;      // anisotropic taps along the footprint's major axis
const float ISOTROPIC_RATIO = 1.25;  // footprints up to this anisotropy take one tap
const float MAX_LOD = 16.0;
// Outer radius of the atmosphere shell, Earth radii: upstream's ATMO, and camera.mjs
// ATMOSPHERE_RADIUS, which sizes the effect item to the shell.
const float ATMOSPHERE_RADIUS = 1.03;
// Radius of the cloud shell, Earth radii: upstream's SphereGeometry(1.006, …) of the clouds.
const float CLOUD_RADIUS = 1.006;
// The cloud shadow samples the cloud map this far towards the Sun in (u, v): upstream's
// vUv + vec2(sunDir.x, sunDir.y) · 0.0015.
const float CLOUD_SHADOW_OFFSET = 0.0015;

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

// --- Solar eclipse (upstream's occult and moonShadow) --------------------------------
// The geometry differs from upstream's: the Sun–Moon separation is taken from the cross and
// dot products (acos of a value near 1 steps coarser than the umbra in float32), the Sun's
// direction is from the point to the Sun's centre (the Sun's parallax), and the point is lifted
// to the WGS 84 ellipsoid (the maps are geodetic). The radii are the Moon's k and the Sun's
// true angular radius. Outside an eclipse (eclipseOn 0) both terms return 1.0 before any work.

const float MOON_RADIUS = 0.2725076;            // the Moon's radius, Earth equatorial radii
const float WGS84_E2 = 0.00669437999014;        // WGS 84 first eccentricity squared
// The deepest darkening, upstream's 0.985: the umbra keeps 1.5 % of the light.
const float ECLIPSE_DEPTH = 0.985;
// Upstream's exponent of the hidden fraction at the surface: it widens the dark core around the
// umbra. Martin confirms the look on the 4K screens; the clouds take the fraction linearly.
const float ECLIPSE_SURFACE_EXPONENT = 0.6;

// The fraction of the Sun's disc a sphere covers, from their angular radii ab (the Moon) and
// as (the Sun) and the separation of their centres, radians: upstream's smoothstep from first
// contact (sep = ab + as) to full overlap (sep = |ab − as|), at most (ab / as)².
float occult(float ab, float as, float sep)
{
    if (sep >= ab + as)
        return 0.0;
    float total = min(1.0, (ab * ab) / (as * as));
    float t = clamp((ab + as - sep) / max(ab + as - abs(ab - as), 1e-6), 0.0, 1.0);
    return total * t * t * (3.0 - 2.0 * t);
}

// The hidden fraction of the Sun at the surface point with unit normal P, 0 outside the
// penumbra. The cheap angular pre-test returns 0 where the separation exceeds the largest that
// hides any sunlight (eclipseCos).
float sunHidden(vec3 P)
{
    vec3 Pe = vec3(P.x, (1.0 - WGS84_E2) * P.y, P.z) * inversesqrt(1.0 - WGS84_E2 * P.y * P.y);
    vec3 toM = moonPos - Pe;
    float dm = length(toM);
    vec3 u = toM / dm;
    vec3 s = normalize(sunPos - Pe);
    float c = dot(u, s);
    if (c < eclipseCos)
        return 0.0;
    float sep = atan(length(cross(u, s)), c);
    return occult(asin(min(MOON_RADIUS / dm, 1.0)), sunRadius, sep);
}

// The solar eclipse at the surface: 1 − 0.985 · hidden^0.6, exactly 1.0 where nothing is hidden.
float eclipse(vec3 P)
{
    if (eclipseOn < 0.5)
        return 1.0;
    float hidden = sunHidden(P);
    if (hidden <= 0.0)
        return 1.0;
    return 1.0 - ECLIPSE_DEPTH * pow(hidden, ECLIPSE_SURFACE_EXPONENT);
}

// The solar eclipse at the cloud shell, unit normal N: 1 − 0.985 · hidden, no exponent.
float eclipseCloud(vec3 N)
{
    if (eclipseOn < 0.5)
        return 1.0;
    return 1.0 - ECLIPSE_DEPTH * sunHidden(N);
}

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

// City lights from the night map, dimmed under clouds. The night map is stored in linear
// light, so its mip levels and filtered taps are averages of linear light and the threshold
// sees a minified sparse light at its true average, as upstream's. The night map holds faint
// terrain too; only texels whose weighted brightness passes 0.12..0.45 shine.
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
// sRGB to linear light before averaging (sRGB-encoded maps), otherwise taps are averaged
// raw (maps stored in linear light and data maps). The LOD is explicit (no implicit derivatives, so no seam at the ±180°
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

// Equirectangular coordinate of the unit vector N, upstream's sphere UVs with Qt's
// top-left texture origin: u = lon / 2π + 0.5 (lon −180° → 0, lon 0 → 0.5),
// v = 0.5 − lat / π (north at the top).
vec2 sphereUv(vec3 N)
{
    float lat = asin(clamp(N.y, -1.0, 1.0));
    float lon = atan(-N.z, N.x);
    return vec2(lon / (2.0 * PI) + 0.5, 0.5 - lat / PI);
}

// The pixel footprint in (u, v) at the point camPos + t·d of the sphere of radius R with
// unit normal N, for the view ray d (qLen = length of the unnormalised ray): analytic ray
// differentials per device pixel, carried to the sphere and to (u, v), with the pole cap.
//
// Poles: equirectangular rows repeat the same ground 1/cos(lat) times more often than at
// the equator, so the texel footprint along u grows without bound towards a pole. Up to
// MAX_TAPS times the ground footprint (|lat| up to acos(1/MAX_TAPS), about 75.5°) the u
// footprint is taken in texels; further poleward it is capped at MAX_TAPS times the ground
// footprint, treating the extra stretch as repetition. Without the cap the isotropic mip
// level would follow the unbounded u footprint and blur v too, leaving a smeared spot at
// the pole. The same footprint serves every texture sampled at that point.
void sphereFootprint(vec3 d, float qLen, float t, vec3 N, float R, out vec2 duvX, out vec2 duvY)
{
    float dDotN = min(dot(d, N), -1e-4);
    vec3 dqX = planePerPixel * camRight;
    vec3 dqY = -planePerPixel * camUp;
    vec3 ddX = (dqX - d * dot(d, dqX)) / qLen;
    vec3 ddY = (dqY - d * dot(d, dqY)) / qLen;
    // The point moves by dP; the unit normal, which sets (u, v), by dP / R.
    vec3 dNX = (t * ddX - (t * dot(ddX, N) / dDotN) * d) / R;
    vec3 dNY = (t * ddY - (t * dot(ddY, N) / dDotN) * d) / R;
    float rho2 = max(N.x * N.x + N.z * N.z, 1e-8);
    float rho = sqrt(rho2);
    // lon = atan(−z, x): dlon = (z·dx − x·dz) / (x² + z²); lat = asin(y): dlat = dy / ρ.
    duvX = vec2((N.z * dNX.x - N.x * dNX.z) / rho2 / (2.0 * PI), -dNX.y / rho / PI);
    duvY = vec2((N.z * dNY.x - N.x * dNY.z) / rho2 / (2.0 * PI), -dNY.y / rho / PI);
    vec2 uScale = vec2(min(1.0, float(MAX_TAPS) * rho), 1.0);
    duvX *= uScale;
    duvY *= uScale;
}

// --- Clouds (upstream's cloud material and the cloud terms of the Earth material) ----------

// Cloud coverage at uv: the grey value of the cloud map (upstream's cloudAt with coverage
// in the grey value; loaded as data, without sRGB decoding), footprint-filtered.
float cloudAt(vec2 uv, vec2 duvX, vec2 duvY)
{
    return sampleFootprint(cloudMap, cloudTexSize, false, uv, duvX, duvY).r;
}

// The cloud shell where the view ray d enters it (camera outside the shell; tca and m as in
// main()), as upstream's cloud material shades its front faces: linear colour and alpha.
// shellCoverage is the analytic antialiasing of the shell's silhouette. Rays that pass just
// outside the shell's limb shade the shell point closest to the ray, as the surface does.
vec4 cloudShell(vec3 d, float qLen, float tca, float m, float shellCoverage)
{
    float t;
    vec3 Ns;
    if (m < CLOUD_RADIUS) {
        t = tca - sqrt(CLOUD_RADIUS * CLOUD_RADIUS - m * m);
        Ns = (camPos + t * d) / CLOUD_RADIUS;
    } else {
        t = tca;
        Ns = normalize(camPos + tca * d);
    }
    Ns = normalize(Ns);
    vec2 duvX, duvY;
    sphereFootprint(d, qLen, t, Ns, CLOUD_RADIUS, duvX, duvY);
    float a = cloudAt(sphereUv(Ns), duvX, duvY);

    float sunN = dot(Ns, sunDir);
    float light = smoothstep(-0.12, 0.25, sunN) * eclipseCloud(Ns);
    vec3 col = mix(vec3(0.02, 0.025, 0.04), vec3(1.0), light);
    // Clouds at the terminator lit warm.
    float tw = smoothstep(-0.12, 0.02, sunN) * (1.0 - smoothstep(0.02, 0.2, sunN));
    col = mix(col, vec3(1.0, 0.62, 0.38), tw * 0.7);
    return vec4(col, a * mix(0.25, 0.95, light) * shellCoverage);
}

// Upstream's draw order: the surface (linear colour, antialiased against the black
// background by coverage), the cloud shell blended "over" it in the sRGB-encoded framebuffer
// (normal blending, no depth writes), then the atmosphere glow added (it lies behind the
// Earth, so only the uncovered part of a pixel receives it). Returns the sRGB-encoded result.
// Without cloud the result is exactly the composite of the surface and the glow.
vec3 composite(vec3 color, float coverage, vec4 cloud, vec3 glow)
{
    if (cloud.a <= 0.0)
        return linearToSrgb(color * coverage + glow * (1.0 - coverage));
    vec3 over = mix(linearToSrgb(color * coverage), linearToSrgb(cloud.rgb), cloud.a);
    if (coverage >= 1.0)
        return over;
    return linearToSrgb(srgbToLinear(over) + glow * (1.0 - coverage));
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

    // The cloud shell's silhouette coverage, analytic like the limb's. Upstream draws only
    // the shell's front faces, so a camera inside the shell sees no clouds above it.
    float shellCoverage = 0.0;
    if (cloudsOn > 0.5 && tca > 0.0 && dot(camPos, camPos) > CLOUD_RADIUS * CLOUD_RADIUS)
        shellCoverage = clamp(0.5 + (CLOUD_RADIUS - m) / (pixelAngle * tca), 0.0, 1.0);

    // Black, without texture samples: rays pointing away from the Earth (also from inside
    // the shell, where upstream's glow is zero at tca ≤ 0) and rays passing outside the
    // shell.
    if (tca <= 0.0 || (coverage <= 0.0 && shellCoverage <= 0.0 && m >= ATMOSPHERE_RADIUS)) {
        fragColor = vec4(0.0, 0.0, 0.0, 1.0) * qt_Opacity;
        return;
    }

    // Upstream draws the glow on the shell's back faces, additively and depth-tested
    // behind the opaque Earth, so it shows only where the ray misses the Earth: limb pixels
    // mix it with the Earth by coverage. The cloud shell is sampled wherever it covers the
    // pixel; pixels that miss the Earth show the shell (if any) and the glow over black and
    // take no other texture samples.
    vec3 glow = coverage < 1.0 ? atmosphereGlow(d, tca) : vec3(0.0);
    vec4 shell = shellCoverage > 0.0 ? cloudShell(d, qLen, tca, m, shellCoverage) : vec4(0.0);
    if (coverage <= 0.0) {
        fragColor = vec4(composite(vec3(0.0), 0.0, shell, glow), 1.0) * qt_Opacity;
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
    vec2 uv = sphereUv(N);
    vec2 duvX, duvY;
    sphereFootprint(d, qLen, t, N, 1.0, duvX, duvY);

    // Shading: upstream's Earth fragment shader in its order.
    vec3 V = normalize(camPos - P);
    float sunN = dot(N, sunDir);

    // Day/night transition with a soft twilight zone. smoothstep is exactly 0 and 1
    // outside its edges, so the branches below that skip a texture are exact.
    float dayAmt = smoothstep(-0.06, 0.14, sunN);
    float twilight = smoothstep(-0.18, 0.0, sunN) * (1.0 - smoothstep(0.0, 0.22, sunN));

    // Every globe pixel shows the day map (lit, or at 1.2 % on the night side). The
    // normal-specular map and the cloud shadow matter only where dayAmt > 0: where dayAmt
    // is 0 the lit colour is replaced by the night colour and the glint is scaled by
    // dayAmt. The night map matters only where dayAmt < 1: the lights are scaled by
    // 1 − dayAmt. The cloud cover at the surface point only scales the glint and the
    // lights, so it is sampled only where one of them is non-zero.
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
        night = sampleFootprint(nightMap, nightTexSize, false, uv, duvX, duvY);

    float lit = dot(Nb, sunDir);
    vec3 day = pow(dayLinear, vec3(1.12)) * 0.92;
    float ecl = eclipse(P);

    // Cloud shadow: the cloud map offset towards the Sun. This renderer's v grows southward,
    // so upstream's offset vec2(sunDir.x, sunDir.y) is vec2(sunDir.x, −sunDir.y) here.
    float shadow = 0.0;
    if (cloudsOn > 0.5 && dayAmt > 0.0)
        shadow = cloudAt(uv + vec2(sunDir.x, -sunDir.y) * CLOUD_SHADOW_OFFSET, duvX, duvY);
    vec3 color = day * (0.04 + 0.95 * max(lit, 0.0)) * (1.0 - 0.35 * shadow) * ecl;

    // The glint and the lights without clouds; the cover scales them below.
    vec3 glint = oceanGlint(N, V, ocean, dayAmt, 0.0) * ecl;
    vec3 lights = cityLights(night, 0.0) * (1.0 - dayAmt);
    float cloud = 0.0;
    if (cloudsOn > 0.5 && max(max(glint.r, glint.g), glint.b) + max(max(lights.r, lights.g), lights.b) > 0.0)
        cloud = cloudAt(uv, duvX, duvY);
    color += glint * (1.0 - cloud);

    // Twilight tint.
    color = mix(color, color * vec3(1.25, 0.75, 0.5) + vec3(0.06, 0.02, 0.0), twilight * 0.6);

    // Night side: the day map at 1.2 % and the city lights, dimmed under clouds.
    color = mix(color, day * 0.012, 1.0 - dayAmt);
    color += lights * (1.0 - 0.75 * cloud);

    color += rimHaze(N, V, sunN);

    // The Earth (antialiased by its limb coverage), the cloud shell over it, the glow.
    fragColor = vec4(composite(color, coverage, shell, glow), 1.0) * qt_Opacity;
}
