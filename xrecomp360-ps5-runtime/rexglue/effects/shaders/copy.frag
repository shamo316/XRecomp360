#version 450
// SPDX-License-Identifier: GPL-3.0-or-later
// XRecomp360: the picture as it is.
layout (set = 0, binding = 0) uniform sampler2D picture;
layout (location = 0) out vec4 color;
void main() { color = texelFetch(picture, ivec2(gl_FragCoord.xy), 0); }
