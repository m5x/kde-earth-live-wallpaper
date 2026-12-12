// SPDX-License-Identifier: MIT
// Placeholder fragment shader: a time-independent gradient over the item.
#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
};

void main()
{
    fragColor = vec4(qt_TexCoord0.x, qt_TexCoord0.y, 0.5, 1.0) * qt_Opacity;
}
