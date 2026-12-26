// SPDX-License-Identifier: MIT
//
// The globe, its clouds and its atmosphere: one fragment shader on a ShaderEffect that
// covers the screen bounding box of the atmosphere shell. Per pixel it builds the view ray
// and intersects the unit sphere. A globe pixel maps the hit point to the equirectangular
// textures and shades it as upstream's Earth material does: the day map with sunlight and
// relief from the relief picture, the cloud shadows, the sun glint on seas, lakes and rivers
// (where the water map or the tiles say water; suppressed under clouds), the day/night
// transition and the twilight tint, the dark night side with the city lights from the night map
// (dimmed under clouds), and the rim haze on the lit side. The cloud shell of radius CLOUD_RADIUS, as upstream's cloud material draws it, is
// composited over the surface: white in sunlight, dark at night, warm at the terminator. A
// ray that passes the Earth inside the shell of radius ATMOSPHERE_RADIUS gets the
// atmosphere glow, as upstream's atmosphere material does; rays outside the shell are
// black. Each texture is sampled only where it can change the result; black pixels take no
// texture samples, glow-only pixels only the aurora picture's. During a solar eclipse the
// Moon's shadow darkens the surface and the cloud shell (upstream's umbra and penumbra);
// outside one a uniform flag skips it. With an aurora forecast drawn, the auroras are added
// to the composed picture: upstream's flat aurora on one shell of radius AURORA_RADIUS, from
// NOAA's OVATION grid, on the night side around the geomagnetic poles; without one a uniform
// flag skips it. While a detail window is shown, the ground, the lights and the water inside it come
// from tiles of the full-resolution day and night maps instead of the 8K maps and the relief and water
// map; without one a uniform flag skips every read of them.
// See docs/renderer.md.
//
// Ported from Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006, web/index.html, the Earth material with its
// cloud terms and its eclipse shadow (occult, moonShadow), the cloud material (cloudMat,
// cloudAt), the atmosphere material and the aurora material (auroraMat, as applyAurora sets it
// up for the Earth) fragment shaders), Copyright (c) 2026 Henning Sobota,
// MIT License; full text in LICENSE.
//
// Frame: Earth-fixed, as astronomy.mjs latLonToVec (y = north pole, lon 0 → +x,
// lon +90° east → −z), unit sphere = the Earth. The camera arrives as uniforms computed by
// camera.mjs shaderUniforms(); the view ray of a pixel is
//     camForward + a·camRight + b·camUp,  (a, b) = planeMap.xy + qt_TexCoord0 · planeMap.zw.
//
// Colour: the shading is done in linear light and its result encoded to sRGB, as upstream's sRGB
// textures and sRGB output do. The shipped day and night maps are packed pyramids in BC1
// (tools/build-earth-maps.sh, sampleMap()): the GPU decodes the day map's sRGB BC1 to linear
// light before it filters, and the night map is stored in linear light; every level of both is the
// average of the one above in linear light, so sparse city lights at small globe sizes keep their
// light. The relief and water map is a packed pyramid in BC3 (tools/water-map.mjs) and the cloud map
// a picture; both hold linear data and are used raw. An ordinary picture as day, night or relief and
// water map (the tests' fixtures) is sampled as plain RGBA8 with Qt's mip chain: the shader decodes
// each filtered tap of an sRGB day map and uses the others raw. The cloud shell is blended over the
// encoded surface colour, as upstream's blending in its sRGB-encoded framebuffer does; the glow is
// added in linear light.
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
    vec2 dayTexSize;    // day map size in texels (a pyramid's level 0)
    vec2 nightTexSize;  // night map size in texels (a pyramid's level 0)
    vec2 normalTexSize; // relief and water map size in texels (a pyramid's level 0)
    float cloudsOn;     // 1 when a cloud map is bound (cloud mode live or bundled), else 0
    vec2 cloudTexSize;  // size of the whole cloud map in texels, also of a packed one
    // Where the texture holds the rows of the cloud map (cloudTexel()): the map's first row that it holds, as many
    // being left out at the other pole (x), the rows of the texture (y), the rows from one band to the next (z), and
    // 1 for a packed map, else 0 (w). An ordinary map is one band of all its rows.
    vec4 cloudPack;
    // The solar eclipse, from shadow.mjs eclipseUniforms for the scheduler's instant.
    vec3 moonPos;       // the Moon's centre, Earth-fixed, Earth equatorial radii
    vec3 sunPos;        // the Sun's centre, Earth-fixed, Earth equatorial radii
    float sunRadius;    // the Sun's angular radius at the Earth, rad
    float eclipseOn;    // 1 while a solar eclipse is in progress, else 0
    float eclipseCos;   // cos of the largest Sun–Moon separation that hides any sunlight
    // The auroras, from aurora.mjs auroraUniforms for the committed grid and the scheduler's update.
    float auroraOn;     // 1 while a fresh grid with a cell of at least 4 % is drawn, else 0
    vec3 poleN;         // the geomagnetic north pole, unit, Earth-fixed
    vec3 poleS;         // the geomagnetic south pole, unit, Earth-fixed
    float auroraCapCos; // cos of the largest angle from the nearer pole at which a cell can glow
    float auroraTime;   // the pattern's phase, s: the grid's Observation Time modulo 3600
    // The day, the night, and the relief and water map: the last level of a packed pyramid, or -1 for
    // an ordinary picture with Qt's mip chain.
    float dayLast;
    float nightLast;
    float normalLast;
    // The detail window, from DetailTiles.qml, in tiles of 60°: its west edge from 180° W eastward (x), its
    // width (y), its north edge from 90° N southward (z), and 1 while a window is shown, else 0 (w).
    vec4 detailWindow;
    // A tile's side without its gutter and the gutter, in texels: the day tiles' (x, y), the night tiles' (z, w).
    vec4 detailTile;
};

layout(binding = 1) uniform sampler2D dayMap;             // colour: a pyramid reads as linear light, a picture as sRGB
layout(binding = 2) uniform sampler2D nightMap;           // linear light, city lights
layout(binding = 3) uniform sampler2D normalSpecularMap;  // linear: R, G = normal x, y; water in a pyramid's alpha, a picture's B
layout(binding = 4) uniform sampler2D cloudMap;           // linear: grey = cloud coverage, or three bands of it (cloudpack.mjs)
// The aurora picture of aurora.mjs, 4096 × 19: ten blocks side by side with the OVATION grid's rows
// (row y = latitude 90° − y, column x = longitude x° E, column 360 = column 0), R = round(% · 2.55),
// block b holding the rows 18 b … 18 b + 18; from column 3610 on, in rows 0 / 1, the ridge of the
// north / south oval (columns 1 … 256 from there the magnetic longitudes, columns 0 and 257 their
// wrapped neighbours; mid colatitude 16 bits in R, G, width 8 bits in B).
layout(binding = 5) uniform sampler2D auroraMap;
// The detail window's tiles, one texture each, without smaller levels: sampler (column mod 2) + 2 (row mod 2)
// holds the tile of that column and row (detail.mjs tilesOf). The GPU decodes the day tiles from sRGB; the night
// tiles are linear light with the water in alpha, the same kind of value as the relief and water map's.
layout(binding = 6) uniform sampler2D dayTile0;
layout(binding = 7) uniform sampler2D dayTile1;
layout(binding = 8) uniform sampler2D dayTile2;
layout(binding = 9) uniform sampler2D dayTile3;
layout(binding = 10) uniform sampler2D nightTile0;
layout(binding = 11) uniform sampler2D nightTile1;
layout(binding = 12) uniform sampler2D nightTile2;
layout(binding = 13) uniform sampler2D nightTile3;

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
// sphere's tangent frame, relief amount 0.35 times share.
vec3 reliefNormal(vec3 N, vec2 ns, float share)
{
    vec3 T = normalize(vec3(-N.z, 0.0, N.x) + 1e-5);
    vec3 B = cross(N, T);
    vec2 nm = ns * 2.0 - 1.0;
    return normalize(N + 0.35 * share * (nm.x * T + nm.y * B));
}

// Sun glint on the water: Blinn-Phong, exponent 60, scaled by how much of the point is water
// (waterOfColour()); upstream uses the geometric normal N here, not the relief normal.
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

// The taps for the pixel footprint given by the texture-coordinate derivatives along the two device-pixel axes
// (duvX, duvY, already capped towards the poles, see sphereFootprint()): 1 to MAX_TAPS taps along the footprint's
// major axis approximate anisotropic filtering, and a footprint up to ISOTROPIC_RATIO : 1 takes a single one. The
// taps are the same for every map twice as wide as high, as all of this shader's are: their number n, the axis they
// lie along, and for a map one texel wide the texels per pixel that remain after them (width) and those along the
// major axis (major). A map's own are these times its width in texels. So a point needs one footprint for all maps.
void footprintTaps(vec2 duvX, vec2 duvY, out int n, out vec2 majorAxisUV, out float width, out float major)
{
    float lenX = length(duvX * vec2(1.0, 0.5)), lenY = length(duvY * vec2(1.0, 0.5));
    major = max(lenX, lenY);
    float minor = max(min(lenX, lenY), 1e-9);
    majorAxisUV = lenX >= lenY ? duvX : duvY;
    n = int(clamp(ceil(major / minor - (ISOTROPIC_RATIO - 1.0)), 1.0, float(MAX_TAPS)));
    width = max(major / float(n), minor);
}

// The place of tap i of n around uv.
vec2 tapAt(vec2 uv, int i, int n, vec2 majorAxisUV)
{
    return uv + ((float(i) + 0.5) / float(n) - 0.5) * majorAxisUV;
}

// The level of detail of a map texels wide.
float levelOfDetail(float width, float texels)
{
    return clamp(log2(width * texels), 0.0, MAX_LOD);
}

// Level l (whole) of a map at uv, bilinear. A packed pyramid's texture holds level 0, texSize texels, on
// top and has 1.5 times its rows; level l ≥ 1 lies below it at x = texSize.x (1 − 2^(1 − l))
// (tools/bc1.mjs pyramidLayout). An ordinary picture is all level 0 (rows 1), read at level mip of Qt's mip
// chain. Every fetch stays half a texel inside its level, so the neighbouring levels and the unused rest
// never bleed in. The ±180° meridian: between the centres of the level's last and first column the
// two are fetched and mixed as the GPU mixes neighbouring columns.
vec4 levelTexel(sampler2D map, vec2 texSize, float rows, float mip, vec2 uv, float l)
{
    float scale = exp2(-l);
    vec2 size = texSize * scale;
    vec2 origin = l < 0.5 ? vec2(0.0) : vec2(texSize.x * (1.0 - 2.0 * scale), texSize.y);
    vec2 packedSize = vec2(texSize.x, rows * texSize.y);
    vec2 at = uv * size;
    vec2 inner = clamp(at, vec2(0.5), size - 0.5);
    vec4 texel = textureLod(map, (origin + inner) / packedSize, mip);
    float across = inner.x - at.x;   // texels beyond the outermost column's centre, 0 inside
    if (across != 0.0) {
        float opposite = across > 0.0 ? size.x - 0.5 : 0.5;
        texel = mix(texel, textureLod(map, (origin + vec2(opposite, inner.y)) / packedSize, mip), abs(across));
    }
    return texel;
}

// A map at uv, filtered over the pixel footprint with the taps of footprintTaps(). texSize is the map's size in
// texels, of a packed pyramid that of its level 0. last is a pyramid's last level: its colours are linear light, and
// because Qt has no mip chain for it, the filtering between levels is done here, with one fetch per tap at a whole
// level (all magnified pixels are at level 0), else one at each of the two nearest levels. last is negative for an
// ordinary picture with Qt's mip chain, which is a pyramid of one level whose fetches name the mip level; its taps are
// decoded from sRGB before averaging when srgb is set, and averaged raw otherwise (maps stored in linear light and data
// maps). The LOD is explicit (no implicit derivatives, so no seam at the ±180° meridian), and textureLod with an
// explicit LOD is valid in non-uniform control flow, so callers sample only where the texture contributes. Both kinds
// of maps take this one path, because the compiler repeats it for every map: a second branch would cost compile time
// three times (docs/renderer.md "Shader variants").
vec4 sampleMap(sampler2D map, vec2 texSize, float last, bool srgb, vec2 uv, int n, vec2 majorAxisUV, float width)
{
    bool pyramid = last >= 0.0;
    float lod = levelOfDetail(width, texSize.x);
    float mip = pyramid ? 0.0 : lod;
    lod = pyramid ? min(lod, last) : 0.0;
    float level = floor(lod), between = lod - level;
    float rows = pyramid ? 1.5 : 1.0;

    vec4 sum = vec4(0.0);
    for (int i = 0; i < MAX_TAPS; ++i) {
        if (i >= n)
            break;
        vec2 tap = tapAt(uv, i, n, majorAxisUV);
        tap.x = fract(tap.x);
        vec4 texel = levelTexel(map, texSize, rows, mip, tap, level);
        if (between > 0.0)
            texel = mix(texel, levelTexel(map, texSize, rows, mip, tap, level + 1.0), between);
        if (srgb && !pyramid)
            texel.rgb = srgbToLinear(texel.rgb);
        sum += texel;
    }
    return sum / float(n);
}

// --- The detail window ------------------------------------------------------------------

const vec2 TILES = vec2(6.0, 3.0);     // columns and rows of 60° × 60° (detail.mjs)
const float DETAIL_EDGE = 0.08;        // width of the blend at the window's edge, tiles: 4.8°
// The share of the coarse relief that goes under the tiles, whose picture shows the terrain itself: upstream's.
const float DETAIL_RELIEF_CUT = 0.85;

// The window's weight at uv: 0 outside it, rising to 1 over DETAIL_EDGE inside its edges. At the poles, where
// the map ends, there is no edge.
float detailWeight(vec2 uv)
{
    float x = mod(uv.x * TILES.x - detailWindow.x, TILES.x);
    float y = uv.y * TILES.y - detailWindow.z;
    float w = smoothstep(0.0, DETAIL_EDGE, x) * smoothstep(0.0, DETAIL_EDGE, detailWindow.y - x);
    return w * (detailWindow.z > 0.5 ? smoothstep(0.0, DETAIL_EDGE, y) : smoothstep(0.0, DETAIL_EDGE, 2.0 - y));
}

// How much of a tile a pixel of that many texels shows: all of it up to 2^0.25 texels, nothing from 2 texels on,
// where the tiles, which have no smaller levels, would alias.
float detailLevelWeight(float texels)
{
    return 1.0 - smoothstep(0.25, 1.0, log2(max(texels, 1e-6)));
}

// Tile slot 0 to 3 of the day tiles (first 0) or of the night tiles (first 4, water in alpha) at st. first is a
// constant at every call, so the compiler, which repeats this for every tap of both callers, drops the other map's
// four fetches.
vec4 tileTexel(int first, int slot, vec2 st)
{
    if (first == 0) {
        if (slot == 0) return textureLod(dayTile0, st, 0.0);
        if (slot == 1) return textureLod(dayTile1, st, 0.0);
        if (slot == 2) return textureLod(dayTile2, st, 0.0);
        return textureLod(dayTile3, st, 0.0);
    }
    if (slot == 0) return textureLod(nightTile0, st, 0.0);
    if (slot == 1) return textureLod(nightTile1, st, 0.0);
    if (slot == 2) return textureLod(nightTile2, st, 0.0);
    return textureLod(nightTile3, st, 0.0);
}

// The day tiles (first 0) or the night tiles (first 4, water in alpha) at uv in linear light, with the taps of
// footprintTaps(). Every tap reads the tile that holds uv: wherever the tiles have a weight, the taps with their
// bilinear neighbours reach less than 3.5 texels beyond it, which lies in the day tiles' gutter of 4; past the night
// tiles' gutter of 3, where the weight is almost 0, the sampler repeats its last texel.
vec4 sampleTile(int first, float core, float gutter, vec2 uv, int n, vec2 majorAxisUV)
{
    vec2 at = vec2(fract(uv.x), uv.y) * TILES;
    vec2 cell = vec2(floor(at.x), clamp(floor(at.y), 0.0, TILES.y - 1.0));
    int slot = int(mod(cell.x, 2.0) + 2.0 * mod(cell.y, 2.0) + 0.5);
    vec4 sum = vec4(0.0);
    for (int i = 0; i < MAX_TAPS; ++i) {
        if (i >= n)
            break;
        vec2 tap = tapAt(at - cell, i, n, majorAxisUV * TILES);
        sum += tileTexel(first, slot, (tap * core + gutter) / (core + 2.0 * gutter));
    }
    return sum / float(n);
}

// The water's value from which a point begins to be water and from which it is water in full. The water map is made for
// this step (tools/water-map.mjs), which narrows the bilinear ramp between two texels to about half a texel. Values
// closer together make the banks harder and show the map's texels in them; values further apart blur them.
const float WATER_FROM = 0.25;
const float WATER_FULL = 0.75;
// The brightness of the ground in linear light from which it begins to be no water and from which it is none, whatever
// the map says: snow, ice, salt and sand. Larger values let sand and the snow on a frozen shore glint, smaller ones
// take the glint from muddy river mouths.
const float WATER_BRIGHT_FROM = 0.2;
const float WATER_BRIGHT_NONE = 0.35;
// The hue from which ground beside water of the map begins to count as water and from which it is water in full: blue
// against red, 0 for grey, 1 for a colour without red. Smaller values let dark forest on a shore glint, larger ones
// leave a dark rim in the blue sea along a coast.
const float WATER_HUE_FROM = 0.4;
const float WATER_HUE_FULL = 0.7;
// The light, blue and red together, around which the water map takes over from a colour too dark to have a hue. A
// larger value makes dark land under the map's soft coasts glint, a smaller one darkens a rim of almost black sea.
const float WATER_HUE_FLOOR = 0.006;
// The part of the green that counts as red in the hue, and the water's value from which it begins to count less and from
// which it does not count. Dark forest without any red has the hue of the sea, and between two texels with a little red
// it would shine in a line one pixel wide. A larger part, or larger values, take the glint from green shallows at a
// coast, a smaller part gives the line back.
const float WATER_GREEN = 0.4;
const float WATER_GREEN_FROM = 0.35;
const float WATER_GREEN_NONE = 0.5;
// The red from which blue ground begins to be ice and from which it is no water. Blue ice has the hue of shallow sea
// but far more red. Smaller values take the glint from pale shallow sea at a coast, larger ones give it to blue ice.
const float WATER_RED_FROM = 0.06;
const float WATER_RED_NONE = 0.1;
// The brightness of snow, from which mixed ground at a shore holds no water. A larger value lets the snow beside the water
// glint, a smaller one leaves a dark line in front of it.
const float WATER_SNOW = 0.7;
// The water's value from which mixed ground begins to glint, a little before other ground does. A larger value leaves a dark
// line at the shore, a smaller one makes rivers in dark snow wider.
const float WATER_SHORE_FROM = 0.2;
// The hue from which ground begins to pass for a mix of snow and water and from which it does in full: 0 is grey, sand and
// soil are redder. Smaller values let pale sand at a coast glint, larger ones leave a dark line at brownish water.
const float WATER_MIX_FROM = -0.2;
const float WATER_MIX_FULL = 0.0;
// The brightness from which ground begins to pass for such a mix and from which it does in full. Smaller values make dark
// rock at a snowy coast glint, larger ones leave a dark line on the water's side.
const float WATER_MIX_DARK = 0.1;
const float WATER_MIX_BRIGHT = 0.2;

// How much of a point is water, from the water's value there (mask: the water map's, the night tiles' or a mix of both)
// and the colour of the ground drawn there in linear light, be it from the 8K map, the tiles or a mix of both. The mask
// decides, except on ground too bright for water. Only beside water of the mask (from an eighth on in full) a blue
// colour is water too, so that a blue coast is as sharp as the picture. That holds while the 8K map is enlarged
// (enlarged: 1 up to one of its texels a pixel, 0 from two on): in a smaller view the colour of a pixel that holds an
// island and its sea is blue as a whole, while the mask knows the share.
// At a shore of snow or ice the picture mixes both and the water, and the mix is too bright for water while it is darker than
// the snow. So grey or bluish ground glints by its share of water: the smaller one of what its brightness and what the mask
// says. Where the mask is all water such ground is ice and stays without a glint. The mix is the same in every view, also
// where a pixel holds snow and water, so it does not depend on `enlarged`.
float waterOfColour(vec3 colour, float mask, float enlarged)
{
    float bright = dot(colour, vec3(0.3, 0.5, 0.2));
    float dark = 1.0 - smoothstep(WATER_BRIGHT_FROM, WATER_BRIGHT_NONE, bright);
    float red = max(colour.r, WATER_GREEN * colour.g * (1.0 - smoothstep(WATER_GREEN_FROM, WATER_GREEN_NONE, mask)));
    float blue = (colour.b - red + WATER_HUE_FLOOR * min(1.0, 2.0 * mask)) / (colour.b + red + WATER_HUE_FLOOR);
    float sea = smoothstep(WATER_HUE_FROM, WATER_HUE_FULL, blue) * (1.0 - smoothstep(WATER_RED_FROM, WATER_RED_NONE, colour.r));
    float mixed = smoothstep(WATER_MIX_FROM, WATER_MIX_FULL, blue) * smoothstep(WATER_MIX_DARK, WATER_MIX_BRIGHT, bright)
        * (1.0 - smoothstep(WATER_FULL, 1.0, mask));
    float shore = mixed * min(max(1.0 - bright / WATER_SNOW, 0.0), smoothstep(WATER_SHORE_FROM, WATER_FULL, mask));
    return max(max(smoothstep(WATER_FROM, WATER_FULL, mask) * dark, shore), sea * min(1.0, 8.0 * mask) * enlarged);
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

// The coverage is the grey value of the cloud map (upstream's cloudAt with coverage in the grey value; loaded as
// data, without sRGB decoding). A packed map (cloudpack.mjs) holds only the rows within 67.5° of latitude, where
// the live server's map has data, as three bands in the red, the green and the blue of a texture a quarter as
// high; beyond them the shader does what the server's map does: it mirrors the rows and fades to one grey.

// The grey of the server's map at the poles, and the distances from the equator between which the map fades to it:
// 76.5° and 87° in heights of the map.
const float CLOUD_POLE = 232.0 / 255.0;
const float CLOUD_FADE_FROM = 76.5 / 180.0;
const float CLOUD_FADE_FULL = 87.0 / 180.0;
// Neighbouring bands share 24 rows, 12 in a packed map decoded at half its size. The texture filter changes from one to
// the other in their middle, so that it reaches 12 or 6 rows without leaving a band: bilinear filtering reads up to 8
// rows from the sample at level 3, up to 4 at level 2.

// The coverage at uv from one bilinear fetch at a level of detail, not yet faded towards the poles. acrossMeridian
// continues a fetch at level 0 over ±180°, where Qt clamps the picture at its edge: within half a texel of it the
// first and the last column are fetched and mixed as the GPU mixes neighbouring columns.
float cloudTexel(vec2 uv, float lod, bool acrossMeridian)
{
    // The row below the first one held, mirrored at that one's edge and at the end of the last. Between them it is not
    // rounded anew, so a packed and a whole map are read at the same place.
    float held = cloudTexSize.y - 2.0 * cloudPack.x;
    float below = abs(clamp(uv.y, 0.0, 1.0) * cloudTexSize.y - cloudPack.x);
    float row = min(below, 2.0 * held - below);
    float margin = 0.5 * (cloudPack.y - cloudPack.z);
    bool green = cloudPack.w > 0.0 && row >= cloudPack.z + margin, blue = green && row >= 2.0 * cloudPack.z + margin;
    row -= blue ? 2.0 * cloudPack.z : green ? cloudPack.z : 0.0;
    vec2 at = vec2(fract(uv.x), clamp(row, 0.5, cloudPack.y - 0.5) / cloudPack.y);
    vec3 bands = textureLod(cloudMap, at, lod).rgb;
    if (acrossMeridian) {
        float x = at.x * cloudTexSize.x;
        float across = clamp(x, 0.5, cloudTexSize.x - 0.5) - x;   // texels beyond the outermost column's centre
        if (across != 0.0)
            bands = mix(bands, textureLod(cloudMap, vec2(across > 0.0 ? 1.0 : 0.0, at.y), lod).rgb, abs(across));
    }
    return blue ? bands.b : green ? bands.g : bands.r;
}

// The coverage of a sample at uv with the fade of a packed map; an ordinary map holds its own.
float cloudFaded(float grey, vec2 uv)
{
    return mix(grey, CLOUD_POLE, cloudPack.w * smoothstep(CLOUD_FADE_FROM, CLOUD_FADE_FULL, abs(uv.y - 0.5)));
}

// Cloud coverage at uv for the cloud shadow and the cover over the glint and the lights, with the taps of
// footprintTaps().
float cloudAt(vec2 uv, int n, vec2 majorAxisUV, float width)
{
    float lod = levelOfDetail(width, cloudTexSize.x);
    float sum = 0.0;
    for (int i = 0; i < MAX_TAPS; ++i) {
        if (i >= n)
            break;
        sum += cloudTexel(tapAt(uv, i, n, majorAxisUV), lod, false);
    }
    return cloudFaded(sum / float(n), uv);
}

// Cloud coverage at uv for the cloud shell. Where the map is enlarged in both directions, bilinear filtering would
// show its texels as a grid of facets. There a cubic B-spline takes over, whose share rises from 0 at 1 pixel per
// texel to 1 from 2 pixels per texel on. Per axis the four weights of the mixed filter are paired, and each pair is
// one bilinear fetch between its two texels, so the 4 × 4 texels take four fetches. With a share of 0 the four
// fetches are the bilinear filter itself. Both kinds of samples share one loop (see sampleMap()).
float cloudSoftAt(vec2 uv, vec2 duvX, vec2 duvY)
{
    int n;
    vec2 majorAxisUV;
    float width, major;
    footprintTaps(duvX, duvY, n, majorAxisUV, width, major);
    float lod = levelOfDetail(width, cloudTexSize.x);
    float soft = smoothstep(0.0, 1.0, -log2(max(major * cloudTexSize.x, 1e-6)));

    vec2 p = uv * cloudTexSize - 0.5, f = fract(p), g = 1.0 - f;
    vec2 centre = floor(p) + 0.5;                      // of the texel up and left of uv: the second of the four
    vec2 w0 = soft * g * g * g / 6.0, w3 = soft * f * f * f / 6.0;
    vec2 w1 = mix(g, (4.0 - 6.0 * f * f + 3.0 * f * f * f) / 6.0, soft);
    vec2 far = clamp(1.0 - w0 - w1, 1e-6, 1.0 - 1e-6);  // the weight of the third and the fourth
    vec2 low = (centre - 1.0 + w1 / (1.0 - far)) / cloudTexSize, high = (centre + 1.0 + w3 / far) / cloudTexSize;

    if (soft > 0.0)
        n = MAX_TAPS;
    float sum = 0.0;
    for (int i = 0; i < MAX_TAPS; ++i) {
        if (i >= n)
            break;
        vec2 tap = tapAt(uv, i, n, majorAxisUV);
        float weight = 1.0 / float(n);
        if (soft > 0.0) {
            bool east = i == 1 || i == 3, south = i >= 2;
            tap = vec2(east ? high.x : low.x, south ? high.y : low.y);
            weight = (east ? far.x : 1.0 - far.x) * (south ? far.y : 1.0 - far.y);
        }
        sum += weight * cloudTexel(tap, lod, soft > 0.0);
    }
    return cloudFaded(sum, uv);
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
    float a = cloudSoftAt(sphereUv(Ns), duvX, duvY);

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
    vec3 behind = glow * (1.0 - coverage);
    vec3 over = linearToSrgb(cloud.a > 0.0 ? color * coverage : color * coverage + behind);
    if (cloud.a > 0.0) {
        over = mix(over, linearToSrgb(cloud.rgb), cloud.a);
        if (coverage < 1.0)
            over = linearToSrgb(srgbToLinear(over) + behind);
    }
    return over;
}

// --- Auroras (upstream's aurora material, the Earth's flat layer) ----------------------------
// Upstream draws the Earth's auroras on the front faces of one shell, additively, sRGB-encoded,
// with the OVATION grid as brightness and the ridge of each oval as the place of its arcs. Three
// deviations: the pattern's noise is periodic in magnetic longitude (no seam at ±180°), the grid
// is sampled at texel centres (cell L at longitude L), and the phase is the file's Observation
// Time (auroraTime), so the pattern does not move between two files. Every exit before the grid
// fetch is exact: the term is 0 there.

// Radius of the aurora shell, Earth radii: upstream's SphereGeometry(1.010, …) of layer 0.
const float AURORA_RADIUS = 1.010;
// The grid picture (aurora.mjs combinedRgba): the grid's rows in blocks side by side, each 361 columns
// wide and 18 steps of latitude high (19 rows: neighbours share a row), and right of them the ridge.
const vec2 AURORA_TEX_SIZE = vec2(4096.0, 19.0);
const float AURORA_COLUMNS = 361.0;
const float AURORA_BLOCKS = 10.0;
const float AURORA_BLOCK_STEPS = 18.0;
const float AURORA_RIDGE_N = 256.0;
const float RIDGE_MID_SCALE = 60.0 * PI / 180.0;    // aurora.mjs RIDGE_MID_SCALE
const float RIDGE_WIDTH_SCALE = 12.0 * PI / 180.0;  // aurora.mjs RIDGE_WIDTH_SCALE
// The pattern's periods per revolution of magnetic longitude: the integers nearest upstream's
// frequencies per radian times 2π (4, 11, 2.5, 20 and 2 per radian), so each noise repeats
// after one revolution.
const float AURORA_FOLD1_N = 25.0;
const float AURORA_FOLD2_N = 69.0;
const float AURORA_GAP1_N = 16.0;
const float AURORA_KNOT_N = 126.0;
const float AURORA_GAP2_N = 13.0;

// Upstream's hash and value noise, the lattice wrapped in x with the integer period n.
float auroraHash(vec2 p)
{
    return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float auroraNoise(vec2 p, float n)
{
    vec2 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float x0 = mod(i.x, n), x1 = mod(i.x + 1.0, n);
    return mix(mix(auroraHash(vec2(x0, i.y)), auroraHash(vec2(x1, i.y)), f.x),
               mix(auroraHash(vec2(x0, i.y + 1.0)), auroraHash(vec2(x1, i.y + 1.0)), f.x), f.y);
}

// The ridge of the oval at magnetic longitude phi (rad): x = mid colatitude, y = width (rad).
// Two fetches at texel centres of the ridge row; the 16-bit mid is decoded before it is
// interpolated.
vec2 auroraRidge(float phi, bool north)
{
    float x = fract(phi / (2.0 * PI)) * AURORA_RIDGE_N - 0.5;
    float i0 = floor(x), f = x - i0;
    float u = AURORA_BLOCKS * AURORA_COLUMNS + i0, v = (north ? 0.5 : 1.5) / AURORA_TEX_SIZE.y;
    vec3 a = textureLod(auroraMap, vec2((u + 1.5) / AURORA_TEX_SIZE.x, v), 0.0).rgb;
    vec3 b = textureLod(auroraMap, vec2((u + 2.5) / AURORA_TEX_SIZE.x, v), 0.0).rgb;
    float ma = (floor(a.r * 255.0 + 0.5) * 256.0 + floor(a.g * 255.0 + 0.5)) / 65535.0;
    float mb = (floor(b.r * 255.0 + 0.5) * 256.0 + floor(b.g * 255.0 + 0.5)) / 65535.0;
    return vec2(mix(ma, mb, f) * RIDGE_MID_SCALE, mix(a.b, b.b, f) * RIDGE_WIDTH_SCALE);
}

// The aurora for the view ray d from camPos (tca, m as in main()), sRGB-encoded, to be added to
// the encoded composite as upstream's additive blending adds it. The ray's near intersection
// with the shell is the point; 0 before any fetch where the ray misses the shell, the camera is
// inside it (upstream draws its front faces only), the point is on the day side (upstream's
// dark is 0 from sP = 0.06) or outside the cap around the poles; then one grid fetch, and only
// above upstream's discard floor the two ridge fetches and the pattern (five noise calls).
vec3 auroraFlat(vec3 d, float tca, float m)
{
    if (tca <= 0.0 || m >= AURORA_RADIUS || dot(camPos, camPos) <= AURORA_RADIUS * AURORA_RADIUS)
        return vec3(0.0);
    float t = tca - sqrt(AURORA_RADIUS * AURORA_RADIUS - m * m);
    vec3 X = camPos + t * d;
    vec3 P = X / AURORA_RADIUS;
    float sP = dot(P, sunDir);
    if (sP >= 0.06)
        return vec3(0.0);
    float cN = dot(P, poleN), cS = dot(P, poleS);
    if (max(cN, cS) < auroraCapCos)
        return vec3(0.0);

    // The grid, bilinear, at texel centres, in the block that holds the point's latitude: column 360
    // repeats column 0 (no wrap mode), and a block's last row is the next one's first, so the four
    // texels lie in one block.
    float lat = degrees(asin(clamp(P.y, -1.0, 1.0)));
    float lon = degrees(atan(-P.z, P.x));
    lon = lon < 0.0 ? lon + 360.0 : lon;
    float row = clamp(90.0 - lat, 0.0, 180.0);
    float block = min(floor(row / AURORA_BLOCK_STEPS), AURORA_BLOCKS - 1.0);
    vec2 uv = vec2(AURORA_COLUMNS * block + lon + 0.5, row - AURORA_BLOCK_STEPS * block + 0.5) / AURORA_TEX_SIZE;
    float I = smoothstep(0.04, 0.45, textureLod(auroraMap, uv, 0.0).r);
    if (I < 0.002)
        return vec3(0.0);

    // Upstream's magnetic frame, ridge and pattern.
    bool north = cN > 0.0;
    vec3 pole = north ? poleN : poleS;
    float c = acos(clamp(north ? cN : cS, -1.0, 1.0));
    vec3 q1 = normalize(cross(pole, abs(pole.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
    float phi = atan(dot(P, cross(pole, q1)), dot(P, q1));
    vec2 rg = auroraRidge(phi, north);
    float mid = rg.x, w = max(rg.y, 0.012);
    float time = auroraTime;
    // Magnetic longitude with upstream's drift, in revolutions; each noise takes it times its period.
    float s = (phi + time * 0.004) / (2.0 * PI);
    float fold = (auroraNoise(vec2(AURORA_FOLD1_N * s + time * 0.04, 3.1), AURORA_FOLD1_N) - 0.5) * 0.08
               + (auroraNoise(vec2(AURORA_FOLD2_N * s - time * 0.10, 7.7), AURORA_FOLD2_N) - 0.5) * 0.014;
    float x = c + fold - mid;
    float g1 = smoothstep(0.15, 0.45, auroraNoise(vec2(AURORA_GAP1_N * s + 1.7, time * 0.03), AURORA_GAP1_N));
    float k1 = 0.45 + 1.2 * pow(auroraNoise(vec2(AURORA_KNOT_N * s - time * 0.25, time * 0.4), AURORA_KNOT_N), 2.0);
    float g2 = smoothstep(0.55, 0.8, auroraNoise(vec2(AURORA_GAP2_N * s + 5.3, time * 0.025), AURORA_GAP2_N));
    float th = 0.0016;
    // Upstream's squares pow(u, 2.0), written as products: GLSL leaves pow undefined for u < 0.
    float u1 = (x + 0.25 * w) / th, u2 = (x + 1.0 * w) / th, u3 = (x - 0.2 * w) / (1.1 * w);
    float arc = exp(-u1 * u1) * g1 * k1 + exp(-u2 * u2) * g2 * 0.7;
    float diffuse = exp(-u3 * u3);
    float a = pow(I, 0.7) * (diffuse * 0.12 + 1.7 * arc);
    a *= 1.0 - smoothstep(-0.24, 0.06, sP);
    // Seen obliquely the curtain looks denser.
    vec3 V = normalize(camPos - X);
    a *= 1.0 + 0.8 * pow(1.0 - max(dot(P, V), 0.0), 3.0);
    // Upstream's colour (colorLow) and strength (0.55 for layer 0).
    return linearToSrgb(vec3(0.08, 1.0, 0.32) * a * 0.55);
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
    // pixel; pixels that miss the Earth show the shell (if any), the glow and the auroras over
    // black and take no other texture samples.
    vec3 glow = coverage < 1.0 ? atmosphereGlow(d, tca) : vec3(0.0);
    vec4 shell = shellCoverage > 0.0 ? cloudShell(d, qLen, tca, m, shellCoverage) : vec4(0.0);

    // The globe's linear colour; black where the pixel misses the Earth. composite() and auroraFlat() below
    // serve both kinds of pixels from one place: the compiler repeats a function at every call, and
    // the first frame that draws the globe waits for it (docs/renderer.md "Shader variants").
    vec3 color = vec3(0.0);
    if (coverage > 0.0) {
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
        // relief and water map and the cloud shadow matter only where dayAmt > 0: where dayAmt
        // is 0 the lit colour is replaced by the night colour and the glint is scaled by
        // dayAmt. The night map matters only where dayAmt < 1: the lights are scaled by
        // 1 − dayAmt. The cloud cover at the surface point only scales the glint and the
        // lights, so it is sampled only where one of them is non-zero.
        //
        // Inside a detail window its tiles take the place of the 8K maps, by the window's weight times the
        // weight of the tile's resolution. Where that is 1 the 8K map is not sampled, where it is 0 no tile. The
        // night tile's water takes the place of the water map's by the night tiles' weight; the relief is always the
        // map's.
        float dayDetail = 0.0, nightDetail = 0.0;
        int taps;
        vec2 tapAxisUV;
        float width, major;
        footprintTaps(duvX, duvY, taps, tapAxisUV, width, major);
        float inWindow = detailWindow.w > 0.5 ? detailWeight(uv) : 0.0;
        if (inWindow > 0.0) {
            dayDetail = inWindow * detailLevelWeight(width * TILES.x * detailTile.x);
            nightDetail = inWindow * detailLevelWeight(width * TILES.x * detailTile.z);
        }
        vec3 dayLinear = dayDetail < 1.0 ? sampleMap(dayMap, dayTexSize, dayLast, true, uv, taps, tapAxisUV, width).rgb : vec3(0.0);
        if (dayDetail > 0.0)
            dayLinear = mix(dayLinear, sampleTile(0, detailTile.x, detailTile.y, uv, taps, tapAxisUV).rgb, dayDetail);
        // The night tile gives the water where the Sun shines and the lights where it is dark. At dusk both need it, so
        // it is read here once for both.
        vec4 nightTexel = nightDetail > 0.0 ? sampleTile(4, detailTile.z, detailTile.w, uv, taps, tapAxisUV) : vec4(0.0);
        vec3 Nb = N;
        float ocean = 0.0;
        if (dayAmt > 0.0) {
            vec4 ns = sampleMap(normalSpecularMap, normalTexSize, normalLast, false, uv, taps, tapAxisUV, width);
            Nb = reliefNormal(N, ns.xy, 1.0 - DETAIL_RELIEF_CUT * dayDetail);
            float mask = mix(normalLast < 0.0 ? ns.z : ns.w, nightTexel.a, nightDetail);
            ocean = waterOfColour(dayLinear, mask, 1.0 - smoothstep(1.0, 2.0, width * dayTexSize.x));
        }
        vec3 night = vec3(0.0);
        if (dayAmt < 1.0) {
            if (nightDetail < 1.0)
                night = sampleMap(nightMap, nightTexSize, nightLast, false, uv, taps, tapAxisUV, width).rgb;
            if (nightDetail > 0.0)
                night = mix(night, nightTexel.rgb, nightDetail);
        }

        float lit = dot(Nb, sunDir);
        vec3 day = pow(dayLinear, vec3(1.12)) * 0.92;
        float ecl = eclipse(P);

        // Cloud shadow: the cloud map offset towards the Sun. This renderer's v grows southward,
        // so upstream's offset vec2(sunDir.x, sunDir.y) is vec2(sunDir.x, −sunDir.y) here.
        float shadow = 0.0;
        if (cloudsOn > 0.5 && dayAmt > 0.0)
            shadow = cloudAt(uv + vec2(sunDir.x, -sunDir.y) * CLOUD_SHADOW_OFFSET, taps, tapAxisUV, width);
        color = day * (0.04 + 0.95 * max(lit, 0.0)) * (1.0 - 0.35 * shadow) * ecl;

        // The glint and the lights without clouds; the cover scales them below.
        vec3 glint = oceanGlint(N, V, ocean, dayAmt, 0.0) * ecl;
        vec3 lights = cityLights(night, 0.0) * (1.0 - dayAmt);
        float cloud = 0.0;
        if (cloudsOn > 0.5 && max(max(glint.r, glint.g), glint.b) + max(max(lights.r, lights.g), lights.b) > 0.0)
            cloud = cloudAt(uv, taps, tapAxisUV, width);
        color += glint * (1.0 - cloud);

        // Twilight tint.
        color = mix(color, color * vec3(1.25, 0.75, 0.5) + vec3(0.06, 0.02, 0.0), twilight * 0.6);

        // Night side: the day map at 1.2 % and the city lights, dimmed under clouds.
        color = mix(color, day * 0.012, 1.0 - dayAmt);
        color += lights * (1.0 - 0.75 * cloud);

        color += rimHaze(N, V, sunN);
    }

    // The Earth (antialiased by its limb coverage), the cloud shell over it, the glow; then the
    // auroras added in front of them all.
    vec3 encoded = composite(color, coverage, shell, glow);
    if (auroraOn > 0.5)
        encoded = min(encoded + auroraFlat(d, tca, m), vec3(1.0));
    fragColor = vec4(encoded, 1.0) * qt_Opacity;
}
