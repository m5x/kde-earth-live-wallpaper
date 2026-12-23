// SPDX-License-Identifier: MIT
//
// The marker of the International Space Station: a soft core and a ring that stands still, drawn in a
// square of 16 logical pixels around the station's place and added to the picture (alpha 0 in the
// premultiplied colour). Distances are in halves of the square's side: the core falls from full at 0.12
// to nothing at 0.40, the ring lies at 0.78 with 45 % of the core's brightness, full to 0.06 on both
// sides and gone at 0.16. No discard. See docs/renderer.md "The space station's marker, label and path".
//
// Size, colour, the core's shape and the additive blending are Earth Now's (https://github.com/Hensobo/
// earth-now, commit 3688d667ab5c31df7db08966ccb49c839b381006, web/iss.js lines 29–45, the marker),
// Copyright (c) 2026 Henning Sobota, MIT License; full text in LICENSE. Upstream's ring grows and fades
// without end; this one stands still, so that it costs no redraw, and the core is a little wider.
#version 440

layout(location = 0) in vec2 qt_TexCoord0;

layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec3 markerColour;    // the marker's colour at full brightness
};

void main()
{
    float d = length(qt_TexCoord0 - 0.5) * 2.0;
    float core = 1.0 - smoothstep(0.12, 0.40, d);
    float ring = 0.45 * (1.0 - smoothstep(0.06, 0.16, abs(d - 0.78)));
    fragColor = vec4(markerColour * (core + ring), 0.0) * qt_Opacity;
}
