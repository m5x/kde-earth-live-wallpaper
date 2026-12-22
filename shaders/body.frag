// SPDX-License-Identifier: MIT
//
// The bodies other than the Earth: one fragment shader on a ShaderEffect sized to the body's
// screen rectangle, next to shaders/earth.frag. Per pixel it builds the view ray, intersects the
// unit sphere (the body, in its own radii) with the limb coverage of earth.frag, maps the hit
// point to the body's equirectangular map and lights it with upstream's body material. It draws
// the Moon of the night sky (SkyBodies.qml), the Moon of the Earth & Moon view and the body shown
// instead of the Earth (EarthView.qml). The Earth in front of the Moon hides it along the same ray
// with the Earth's limb coverage. During a lunar eclipse the Earth's shadow darkens the Moon and a
// reddish glow lights the umbra, behind a uniform flag (lunarEclipseOn). For the body shown instead
// of the Earth, the same pass adds the limb haze and the halo shell of a body with an atmosphere
// (haloAmt > 0) and Saturn's rings (ringOuter > 0): the view ray against the ring plane, the rings'
// shadow on the planet and the planet's shadow on the rings. The output is premultiplied: the disc
// and the rings drawn over what lies below with their coverage, the halo added. With haloAmt and
// ringOuter 0 (the Moons) nothing of the halo and the rings runs. With flowAmt > 0 (Jupiter and
// Saturn with the band animation on) the map is read through upstream's band flow with two taps,
// otherwise with one. The Moon map of the night sky and of the Earth & Moon view comes as its northern
// and southern halves side by side (mapHalves), which keeps the picture out of Qt Quick's texture
// atlas. See docs/renderer.md "The Moon and
// the planets", "Lunar eclipses" and "Other bodies".
//
// Ported from Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006, web/index.html: planetMat, lines 523–604, with the
// Moon's values of moonMat, lines 1289–1292: rough 0.55 and the night-side ambient; the lunar
// eclipse's occult() and its shadowR block, lines 589–595; the rings' shadow on the planet, lines
// 579–586, and the limb haze, lines 599–601; haloMat, lines 607–625; the ring material ringMat,
// lines 628–650; the band flow albedoAt, lines 554–569; the night-side ambient raised near inferior
// conjunction, frame() lines 1993–2003, which sets this shader's ambient uniform), Copyright (c) 2026 Henning Sobota, MIT
// License; full text in LICENSE. Deviations
// in the eclipse term: the Earth's radius is enlarged by Danjon's rule, the Sun's radius and
// direction are those seen from the Moon (shadow.mjs), and the separation uses atan instead of
// acos. Deviations in the halo and the rings: upstream draws them as separate meshes (a back-faced
// shell of radius 1.025 added over the frame, a double-sided ring mesh blended after the planet);
// here they are found along the same view ray in the one pass and composited in the order of their
// distance along it.
//
// Frame: the body's own frame in the latLonToVec layout (y = north pole, longitude 0 → +x,
// longitude 90° east → −z; Saturn's ring plane is y = 0), lengths in body radii. The camera and the
// Sun arrive as uniforms computed by skybodies.mjs skyMoon() or, for the body shown instead of the
// Earth, by camera.mjs shaderUniforms() (camera.mjs's conventions), the eclipse's geometry from
// shadow.mjs lunarShadowGeometry() in the same frame; the view ray of a pixel is
//     camForward + a·camRight + b·camUp,  (a, b) = planeMap.xy + qt_TexCoord0 · planeMap.zw.
//
// Colour: the map is sRGB-encoded and sampled as plain RGBA8; the texel is decoded to linear
// light, lit in linear light and encoded to sRGB. The ring map is sRGB colour with the rings'
// opacity in alpha; Qt Quick uploads it premultiplied, so its colour is divided by alpha first.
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
    vec2 mapTexSize;     // size of the whole body map in texels
    float mapHalves;     // 1: bodyMap holds the map's northern and southern halves side by side; 0: the map
    vec3 ambient;        // the body's night-side ambient (linear): upstream's, raised for the body shown
                         // instead of the Earth near inferior conjunction (bodylook.mjs nightAmbient)
    float rough;         // upstream's Minnaert exponent
    vec3 earthPos;       // the Earth's centre, body radii, body frame
    float earthRadius;   // the Earth's radius in body radii
    float lunarEclipseOn;   // 1 while the Earth's shadow can darken the Moon (shadow.mjs penumbral), else 0
    vec3 shadowPos;         // the Earth's centre seen from the Moon's centre, body radii, body frame (shadow.mjs)
    vec3 shadowSunDir;      // unit direction to the Sun from the Moon's centre, body frame (shadow.mjs)
    float shadowRadius;     // the Earth's radius times Danjon's enlargement, body radii
    float shadowSunRadius;  // the Sun's angular radius seen from the Moon, rad
    vec3 haloColor;      // upstream's halo colour (limb haze and halo shell)
    float haloAmt;       // upstream's haloAmt; 0 = no haze and no halo
    float ringInner;     // the rings' inner radius, body radii
    float ringOuter;     // the rings' outer radius, body radii; 0 = no rings
    float flowAmt;       // the band flow's amount (bodylook.mjs flow.amount); 0 = the bands stand still
    float flowTime;      // the band flow's phase in [0, 1) (pacing.mjs bandPhase)
    vec3 vortex;         // the vortex: centre u, v (the package's map convention) and radius, map units
};

layout(binding = 1) uniform sampler2D bodyMap;   // sRGB colour, equirectangular (in halves: mapHalves)
layout(binding = 2) uniform sampler2D ringMap;   // sRGB colour and opacity along u (inner → outer edge)

const float PI = 3.14159265358979;
// Upstream's halo shell radius (haloMat's sphere), body radii.
const float HALO_RADIUS = 1.025;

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

// Level `level` (a whole number) of the map in halves at uv: what bilinear filtering of the whole map
// gives there. bodyMap holds the northern half on its left and the southern half on its right, in the
// whole map's texels, so its mip levels hold the whole map's texels too, down to the level with one
// row per half. Next to the equator the two rows to blend lie in different halves: one tap in each,
// at the centre of its row, blended with the filter's weight. On the levels whose rows would span the
// equator the two halves are averaged.
vec3 halvesLevel(vec2 uv, float level)
{
    vec2 size = max(mapTexSize / exp2(level), vec2(1.0));
    // The columns end at the map's edges, not in the other half.
    float x = clamp(uv.x, 0.5 / size.x, 1.0 - 0.5 / size.x) * 0.5;
    float south = size.y < 1.5 ? 0.5 : clamp(uv.y * size.y + 0.5 - 0.5 * size.y, 0.0, 1.0);
    float halfTexel = 1.0 / max(size.y, 2.0);
    vec3 c = vec3(0.0);
    if (south < 1.0)
        c += (1.0 - south) * textureLod(bodyMap, vec2(x, min(2.0 * uv.y, 1.0 - halfTexel)), level).rgb;
    if (south > 0.0)
        c += south * textureLod(bodyMap, vec2(x + 0.5, max(2.0 * uv.y - 1.0, halfTexel)), level).rgb;
    return c;
}

// One read of the body map at uv with the level of detail lod, linear colour: one tap, and of a map in
// halves also one tap where both levels the level of detail blends lie clear of the halves' edges.
vec3 mapAt(vec2 uv, float lod)
{
    vec2 p = vec2(fract(uv.x), clamp(uv.y, 0.0, 1.0));
    if (mapHalves < 0.5)
        return srgbToLinear(textureLod(bodyMap, p, lod).rgb);
    float level = min(lod, log2(mapTexSize.x)), fine = floor(level);
    // The coarser level's texels.
    vec2 size = mapTexSize / exp2(fine + 1.0);
    if (size.y > 1.5 && abs(p.y - 0.5) * size.y >= 0.5 && abs(p.x - 0.5) * size.x <= 0.5 * size.x - 0.5)
        return srgbToLinear(textureLod(bodyMap, p.y < 0.5 ? vec2(0.5 * p.x, 2.0 * p.y) : vec2(0.5 * p.x + 0.5, 2.0 * p.y - 1.0), level).rgb);
    return srgbToLinear(mix(halvesLevel(p, fine), halvesLevel(p, fine + 1.0), level - fine));
}

// Upstream's albedoAt: the cloud bands of the gas giants flow against each other along u and the
// vortex turns; two phases half a cycle apart are cross-faded so that the map never stretches
// beyond half a cycle's flow. In the package's map convention v = 0 is the north pole (upstream's
// three.js sphere has v = 1 there), so the latitude is (0.5 − v)·π and the swirl's v component
// changes sign. With flowAmt 0 it is the single tap.
vec3 albedoAt(vec2 uv, float lod)
{
    if (flowAmt <= 0.0)
        return mapAt(uv, lod);
    float lat = (0.5 - uv.y) * PI;
    vec2 flow = vec2((sin(lat * 13.0) * 0.65 + sin(lat * 6.0 + 1.3) * 0.35) * 0.0035, 0.0);
    vec2 d = (uv - vortex.xy) * vec2(2.0, 1.0);
    float w = exp(-dot(d, d) / (vortex.z * vortex.z));
    flow += vec2(-d.y, d.x * 0.5) * w * 0.35;
    flow *= flowAmt;
    float p0 = fract(flowTime), p1 = fract(flowTime + 0.5);
    return mix(mapAt(uv + flow * (p0 - 0.5), lod), mapAt(uv + flow * (p1 - 0.5), lod), abs(p0 - 0.5) * 2.0);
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

// --- Halo and rings -------------------------------------------------------------------

// The ring at radius r (body radii): linear colour and opacity. The strip has no mipmaps; one tap
// at level 0 in the middle row.
vec4 ringAt(float r)
{
    vec4 t = textureLod(ringMap, vec2((r - ringInner) / (ringOuter - ringInner), 0.5), 0.0);
    return vec4(srgbToLinear(t.a > 0.0 ? t.rgb / t.a : vec3(0.0)), t.a);
}

// Upstream's haloMat for a ray that passes the planet: the closest approach to the centre inside
// the shell, linear colour.
vec3 haloGlow(vec3 d, float tca)
{
    float t = max(tca, 0.0);
    vec3 closest = camPos + d * t;
    float h = (length(closest) - 1.0) / (HALO_RADIUS - 1.0);
    float g = pow(clamp(1.0 - h, 0.0, 1.0), 2.5) * smoothstep(0.0, 0.08, t);
    float lit = smoothstep(-0.15, 0.3, dot(normalize(closest), sunDir));
    return haloColor * g * lit * haloAmt;
}

// --- The disc ------------------------------------------------------------------------

// The lit disc at a pixel the body covers (coverage > 0): premultiplied sRGB with alpha the
// coverage, less the Earth in front of it; tBody is the distance to the hit point.
vec4 shadeBody(vec3 d, float tca, float m, float pixelAngle, float coverage, out float tBody)
{
    // The hit point, or for a limb pixel whose ray misses the closest point of the sphere.
    vec3 P = m < 1.0 ? camPos + (tca - sqrt(1.0 - m * m)) * d : normalize(camPos + tca * d);
    tBody = dot(P - camPos, d);

    // The level of detail of the pixel's footprint on the map: texels per radian of the map times
    // the footprint (distance × pixel angle / obliquity). One tap, two with the band flow on.
    float texelsPerRad = mapTexSize.x / (2.0 * PI);
    float lod = max(log2(pixelAngle * tBody / max(dot(-d, P), 0.05) * texelsPerRad), 0.0);
    vec3 albedo = albedoAt(sphereUv(P), lod);

    // Upstream's body light: Minnaert with rough, and the ambient on the night side.
    vec3 V = normalize(camPos - P);
    float mu0 = dot(P, sunDir), mu = max(dot(P, V), 0.0);
    float light = mu0 > 0.0 ? pow(mu0, rough) * pow(max(mu, 0.05), rough - 1.0) : 0.0;
    light = min(light * smoothstep(-0.02, 0.06, mu0) * 1.08, 1.4);
    // The rings' shadow on the planet: where the ray from P towards the Sun crosses the ring plane.
    if (ringOuter > 0.0 && abs(sunDir.y) > 1e-4) {
        float t = -P.y / sunDir.y;
        if (t > 0.0) {
            float r = length((P + sunDir * t).xz);
            if (r > ringInner && r < ringOuter)
                light *= 1.0 - 0.8 * ringAt(r).a;
        }
    }
    vec3 night = ambient * 2.5 * (1.0 - smoothstep(0.0, 0.2, mu0));
    vec3 color = albedo * (light + night);

    // During a lunar eclipse (the flag), the Earth's shadow dims the sunlight and adds the glow;
    // with the flag off nothing of it runs and the colour stays as above.
    if (lunarEclipseOn > 0.5) {
        vec3 glow;
        float hidden = lunarShadow(P, mu0, glow);
        color = albedo * (light * (1.0 - hidden) + night + glow);
    }
    // Upstream's haze at the limb of the day side (0 without a halo).
    if (haloAmt > 0.0)
        color += haloColor * pow(1.0 - mu, 3.0) * haloAmt * 0.6 * smoothstep(-0.1, 0.35, mu0);

    // The Earth in front of the body hides it: its limb coverage along this ray.
    vec3 toE = earthPos - camPos;
    float tE = dot(toE, d);
    float mE = sqrt(max(dot(toE, toE) - tE * tE, 0.0));
    float earthCov = tE > 0.0 && tE < tBody ? clamp(0.5 + (earthRadius - mE) / (pixelAngle * tE), 0.0, 1.0) : 0.0;

    // Premultiplied, over what lies below.
    float a = coverage * (1.0 - earthCov);
    return vec4(linearToSrgb(color) * a, a);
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
    bool rings = ringOuter > 0.0;
    bool halo = haloAmt > 0.0;
    if (coverage <= 0.0 && !rings && !halo) {
        fragColor = vec4(0.0);
        return;
    }

    // The planet and the halo, premultiplied sRGB: the disc with its coverage, the halo added
    // outside it.
    vec4 outColor = vec4(0.0);
    float tBody = 1e30;
    if (coverage > 0.0)
        outColor = shadeBody(d, tca, m, pixelAngle, coverage, tBody);
    if (halo && coverage < 1.0 && tca > 0.0 && m < HALO_RADIUS)
        outColor.rgb += linearToSrgb(haloGlow(d, tca)) * (1.0 - coverage);

    // Saturn's rings: the ray against the plane y = 0. In front of the planet they are drawn over
    // it, behind it only where the planet does not cover.
    if (rings && abs(d.y) > 1e-6) {
        float tr = -camPos.y / d.y;
        vec3 R = camPos + tr * d;
        float r = length(R.xz);
        if (tr > 0.0 && r > ringInner && r < ringOuter) {
            vec4 tx = ringAt(r);
            // The planet's shadow on the rings: the ray from R towards the Sun meets the sphere.
            float b = dot(R, sunDir), c = dot(R, R) - 1.0, disc = b * b - c;
            float shadow = (disc > 0.0 && -b - sqrt(disc) > 0.0) ? 0.04 : 1.0;
            // Seen from the unlit side, only light passing through the rings shows.
            bool sameSide = sign(camPos.y) == sign(sunDir.y);
            float lit = sameSide ? 0.25 + 0.95 * abs(sunDir.y) / (abs(sunDir.y) + 0.05) : 0.35 * (1.0 - 0.6 * tx.a);
            vec4 ring = vec4(linearToSrgb(tx.rgb * lit * shadow) * tx.a, tx.a);
            if (tr < tBody)
                outColor = ring + outColor * (1.0 - ring.a);
            else
                outColor = outColor + ring * (1.0 - outColor.a);
        }
    }
    fragColor = outColor * qt_Opacity;
}
