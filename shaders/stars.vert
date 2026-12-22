// SPDX-License-Identifier: MIT
//
// The star field, vertex stage: places one screen-aligned quad per star of the star table
// (package/contents/textures/star-table.png) at the star's true direction. The quad's
// fragments (shaders/stars.frag) spread the star's light as a pixel-integrated Gaussian and
// add it over the globe. See docs/renderer.md "Night sky".
//
// Mesh: a GridMesh of resolution (4·N − 1, 1) for N stars; every 4 vertex columns belong to
// one star. Column 0 collapses onto the quad's top-left corner, columns 1 and 2 are the
// quad's left and right edges, column 3 collapses onto the bottom-right corner, so the cells
// between two quads have no area. A star's record is read from the table in this stage
// (3 nearest-filtered texel fetches per vertex): RA and Dec (J2000.0 equinox) as 24-bit
// values, then the V magnitude and the B−V colour index as bytes (data/sky-tables.mjs); a row holds
// recordsPerRow records and zero padding.
//
// Position: the J2000.0 sky vector latLonToVec(Dec, RA) mapped to the Earth-fixed direction
// by skyToEarth (sky.mjs skyMatrix: precession to the date, then the rotation by −GMST). The
// star is at infinity: only the direction is projected, so it does not move with the
// camera's position. A star behind the camera, fully behind the Earth or too faint to add
// light gets a quad far outside the item, which covers no pixel.
//
// Look: the colour ramp from B−V, the brightness lum = exposure · 10^(−0.4·mag) and the
// point size 1.7 + log2(1 + max(lum − 0.6, 0)) are ported from Earth Now
// (https://github.com/Hensobo/earth-now, commit 3688d667ab5c31df7db08966ccb49c839b381006,
// web/index.html lines 1596–1611, the star material), Copyright (c) 2026 Henning Sobota,
// MIT License; full text in LICENSE. Upstream's sprite (peak min(lum^0.7, 1), profile
// 1 − smoothstep(0.35, 1, r/R)) is replaced by a Gaussian of the same flux and FWHM, at
// least minSigma device pixels wide, so a star's summed brightness does not change as it
// moves across the pixel grid. sizeScale (the device pixel ratio) scales the size.
#version 440

layout(location = 0) in vec4 qt_Vertex;
layout(location = 1) in vec2 qt_MultiTexCoord0;

layout(location = 0) out vec2 vPix;      // device px of this vertex in the item
layout(location = 1) out vec2 vCentre;   // the star's centre, device px
layout(location = 2) out vec3 vColour;   // linear colour from B−V
layout(location = 3) out vec2 vLook;     // sigma (device px), flux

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
    vec2 pixelSize;      // item size, device px
    float exposure;      // star exposure (sky.mjs exposure().starExposure)
    float sizeScale;     // multiplies upstream's point size (the device pixel ratio)
    float minSigma;      // smallest Gaussian sigma, device px
    float starsInMesh;   // N, the stars of this mesh
    float firstStar;     // record index of the mesh's first star
    vec2 tableSize;      // star table size, texels
    float recordsPerRow; // records per table row
    float dpr;           // device pixels per item pixel
};

layout(binding = 1) uniform sampler2D starTable;

const float PI = 3.14159265358979;
const float DEG = PI / 180.0;
// Upstream's sprite profile 1 − smoothstep(0.35, 1, r/R) integrates to SPRITE_K · R²
// (SPRITE_K = 2π · 0.238375).
const float SPRITE_K = 1.4977488;
// 2·sqrt(2·ln 2): the FWHM of a Gaussian in units of its sigma.
const float FWHM_PER_SIGMA = 2.35482;
// The full width at half maximum of upstream's sprite profile, in units of its point size.
const float SPRITE_FWHM = 0.675;
// The drawn radius ends where the Gaussian's peak falls below 1/1024.
const float CUTOFF = 1024.0;
// A star whose flux is below this adds no visible light and is not drawn.
const float MIN_FLUX = 1e-4;

// A 24-bit value from a nearest-filtered RGB8 texel (R = high byte).
float decode24(vec3 c)
{
    vec3 b = floor(c * 255.0 + 0.5);
    return b.r * 65536.0 + b.g * 256.0 + b.b;
}

// The texel at column x, row y of the star table, at its centre, without filtering.
vec3 tableTexel(float x, float y)
{
    return textureLod(starTable, vec2((x + 0.5) / tableSize.x, (y + 0.5) / tableSize.y), 0.0).rgb;
}

// Upstream's star colour from B−V: blue-white at −0.3 to orange-red at 1.7.
vec3 starColour(float bv)
{
    float t = clamp((bv + 0.3) / 2.0, 0.0, 1.0);
    return mix(mix(vec3(0.70, 0.80, 1.0), vec3(1.0, 0.97, 0.92), smoothstep(0.0, 0.45, t)),
        vec3(1.0, 0.72, 0.45), smoothstep(0.45, 1.0, t));
}

void main()
{
    float column = floor(qt_MultiTexCoord0.x * (4.0 * starsInMesh - 1.0) + 0.5);
    float star = floor(column / 4.0);
    float corner = column - 4.0 * star;
    float bottom = qt_MultiTexCoord0.y > 0.5 ? 1.0 : 0.0;

    // The record.
    float record = firstStar + star;
    float row = floor(record / recordsPerRow);
    float x0 = (record - row * recordsPerRow) * 3.0;
    vec3 t0 = tableTexel(x0, row);
    vec3 t1 = tableTexel(x0 + 1.0, row);
    vec3 t2 = tableTexel(x0 + 2.0, row);
    float ra = decode24(t0) / 16777216.0 * 2.0 * PI;
    float dec = (decode24(t1) / 16777215.0 * 180.0 - 90.0) * DEG;
    vec3 bytes = floor(t2 * 255.0 + 0.5);
    float mag = bytes.r / 25.0 - 2.0;
    float bv = bytes.g / 100.0 - 0.5;

    // The Earth-fixed direction and its place in the item, device px.
    vec3 eq = vec3(cos(dec) * cos(ra), sin(dec), -cos(dec) * sin(ra));
    vec3 e = (skyToEarth * vec4(eq, 0.0)).xyz;
    float ef = dot(e, camForward);
    vec2 centre = vec2((dot(e, camRight) / ef - planeMap.x) / planeMap.z,
        (dot(e, camUp) / ef - planeMap.y) / planeMap.w) * pixelSize;

    // The look: upstream's brightness and size, as a Gaussian of the sprite's flux and FWHM.
    float lum = exposure * pow(10.0, -0.4 * mag);
    float peak = min(pow(lum, 0.7), 1.0);
    float size = sizeScale * (1.7 + log2(1.0 + max(lum - 0.6, 0.0)));
    float flux = peak * SPRITE_K * 0.25 * size * size;
    float sigma = max(SPRITE_FWHM * size / FWHM_PER_SIGMA, minSigma);
    float radius = sigma * sqrt(2.0 * log(max(flux / (2.0 * PI * sigma * sigma) * CUTOFF, 1.0))) + 1.0;

    // Hidden: behind the camera, fully behind the Earth (the ray to the star passes inside
    // the sphere by more than twice the star's radius), or too faint.
    float tca = -dot(camPos, e);
    float m = sqrt(max(dot(camPos, camPos) - tca * tca, 0.0));
    bool hidden = ef <= 0.0 || (tca > 0.0 && (1.0 - m) / tca > radius * planePerPixel * 2.0) || flux < MIN_FLUX;

    float cx = corner < 1.5 ? -1.0 : 1.0;
    float cy = corner < 0.5 ? -1.0 : (corner > 2.5 ? 1.0 : (bottom > 0.5 ? 1.0 : -1.0));
    vec2 p = hidden ? vec2(-1000.0) : centre + vec2(cx, cy) * radius;

    vPix = p;
    vCentre = centre;
    vColour = starColour(bv);
    vLook = vec2(sigma, flux);
    gl_Position = qt_Matrix * vec4(p / dpr, 0.0, 1.0);
}
