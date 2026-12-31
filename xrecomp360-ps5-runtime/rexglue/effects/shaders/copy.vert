#version 450
// SPDX-License-Identifier: GPL-3.0-or-later
// XRecomp360: a triangle over the whole picture.
void main() { gl_Position = vec4(vec2((gl_VertexIndex << 1) & 2, gl_VertexIndex & 2) * 2.0 - 1.0, 0.0, 1.0); }
