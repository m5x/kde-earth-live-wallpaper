// SPDX-License-Identifier: MIT
//
// A planet of the night sky as a point: the star image of shaders/stars.frag (the star's
// Gaussian of the given flux and sigma, integrated over each device pixel) on a small
// ShaderEffect around the point (SkyBodies.qml), added over what lies below. The Earth hides the
// point with the renderer's own limb coverage, computed for the pixel's ray through the whole
// view exactly as stars.frag computes it: the light is multiplied by the part of the pixel the
// Earth does not cover, so no pixel of the Earth's disc changes and a planet setting behind the
// limb fades like a star. The output alpha is 0, so the item's premultiplied blending adds the
// colour to what lies below. The look (brightness, size, flux, sigma) comes from skybodies.mjs
// starImage, which mirrors shaders/stars.vert. See docs/renderer.md "The Moon and the planets".
//
// Upstream: the star material of Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006, web/index.html lines 1596–1611, MIT), as
// shaders/stars.vert describes.
#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec3 camPos;         // camera position, Earth radii (the whole view)
    vec3 camForward;     // unit view direction
    vec3 camRight;       // unit screen right
    vec3 camUp;          // unit screen up
    vec4 planeMap;       // tangent plane (a, b) at the view's top-left, and its extent
    float planePerPixel; // tangent-plane size of one device pixel
    vec2 viewSize;       // the whole view's size, device px
    vec2 itemOffset;     // this item's top-left in the view, device px
    vec2 itemSize;       // this item's size, device px
    vec2 centre;         // the point's centre in this item, device px
    float sigma;         // the Gaussian's sigma, device px
    float flux;          // the point's summed light
    vec3 colour;         // linear colour
};

// The standard normal cumulative distribution function, from the error function of
// Abramowitz and Stegun 7.1.26 (|error| < 1.5e-7), as in stars.frag.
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
    // The pixel this fragment covers, and the point's Gaussian integrated over it.
    vec2 pix = floor(qt_TexCoord0 * itemSize) + 0.5;
    vec2 delta = pix - centre;
    vec2 lo = (delta - 0.5) / sigma;
    vec2 hi = (delta + 0.5) / sigma;
    float value = flux * (normalCdf(hi.x) - normalCdf(lo.x)) * (normalCdf(hi.y) - normalCdf(lo.y));

    // The view ray through the pixel centre and the Earth's coverage of the pixel, exactly as
    // stars.frag and earth.frag compute the limb coverage.
    vec2 uv = (itemOffset + pix) / viewSize;
    vec3 q = camForward + (planeMap.x + uv.x * planeMap.z) * camRight + (planeMap.y + uv.y * planeMap.w) * camUp;
    float qLen = length(q);
    vec3 d = q / qLen;
    float tca = -dot(camPos, d);
    float m = sqrt(max(dot(camPos, camPos) - tca * tca, 0.0));
    float pixelAngle = planePerPixel / qLen;
    float coverage = tca > 0.0 ? clamp(0.5 + (1.0 - m) / (pixelAngle * tca), 0.0, 1.0) : 0.0;

    fragColor = vec4(encodeSrgb(colour * value * (1.0 - coverage)), 0.0) * qt_Opacity;
}
