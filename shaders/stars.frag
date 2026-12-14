// SPDX-License-Identifier: MIT
//
// The star field, fragment stage: the light of one star in one device pixel of its quad
// (shaders/stars.vert), added over the globe. The value is the star's Gaussian integrated
// over the pixel's area, so a star's summed brightness stays constant as it moves across
// the pixel grid. The Earth hides the star with the renderer's own limb coverage
// (shaders/earth.frag): the light is multiplied by the part of the pixel the Earth does not
// cover, so a setting star fades continuously, no pixel of the Earth's disc changes and a
// star next to the lit limb adds onto the atmosphere glow. The output alpha is 0, so the
// item's premultiplied blending adds the colour to what lies below. See docs/renderer.md
// "Night sky".
//
// Mesh layout, uniforms and the Earth Now attribution of the colour ramp, size and
// brightness formulas (commit 3688d667ab5c31df7db08966ccb49c839b381006, web/index.html
// lines 1596–1611, MIT): see shaders/stars.vert. Both stages declare the same uniform block.
#version 440

layout(location = 0) in vec2 vPix;
layout(location = 1) in vec2 vCentre;
layout(location = 2) in vec3 vColour;
layout(location = 3) in vec2 vLook;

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

// The standard normal cumulative distribution function, from the error function of
// Abramowitz and Stegun 7.1.26 (|error| < 1.5e-7).
float normalCdf(float x)
{
    float z = abs(x) * 0.70710678;
    float t = 1.0 / (1.0 + 0.3275911 * z);
    float y = 1.0 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592)
        * t * exp(-z * z);
    return 0.5 + 0.5 * sign(x) * y;
}

// Linear light to sRGB, clamped to [0, 1].
vec3 encodeSrgb(vec3 c)
{
    c = clamp(c, 0.0, 1.0);
    return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c));
}

void main()
{
    float sigma = vLook.x;
    float flux = vLook.y;

    // The pixel this fragment covers, and the star's Gaussian integrated over it.
    vec2 pix = floor(vPix) + 0.5;
    vec2 delta = pix - vCentre;
    vec2 lo = (delta - 0.5) / sigma;
    vec2 hi = (delta + 0.5) / sigma;
    float value = flux * (normalCdf(hi.x) - normalCdf(lo.x)) * (normalCdf(hi.y) - normalCdf(lo.y));

    // The view ray through the pixel centre and the Earth's coverage of the pixel, exactly as
    // shaders/earth.frag computes its limb coverage.
    vec2 uv = pix / pixelSize;
    vec3 q = camForward + (planeMap.x + uv.x * planeMap.z) * camRight + (planeMap.y + uv.y * planeMap.w) * camUp;
    float qLen = length(q);
    vec3 d = q / qLen;
    float tca = -dot(camPos, d);
    float m = sqrt(max(dot(camPos, camPos) - tca * tca, 0.0));
    float pixelAngle = planePerPixel / qLen;
    float coverage = tca > 0.0 ? clamp(0.5 + (1.0 - m) / (pixelAngle * tca), 0.0, 1.0) : 0.0;

    fragColor = vec4(encodeSrgb(vColour * value * (1.0 - coverage)), 0.0) * qt_Opacity;
}
