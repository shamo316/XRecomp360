#version 450
// SPDX-License-Identifier: GPL-3.0-or-later
layout(push_constant) uniform Values { float angle; float aspect; };
layout(location = 0) out vec3 colour;
void main() {
  const vec3 colours[3] = vec3[](vec3(1, 0, 0), vec3(0, 1, 0), vec3(0, 0, 1));
  float at = angle + gl_VertexIndex * 2.0943951;
  gl_Position = vec4(sin(at) * 0.8 / aspect, -cos(at) * 0.8, 0, 1);
  colour = colours[gl_VertexIndex];
}
