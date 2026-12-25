#include vertex

void main() {
  VS_BEGIN;
  pos = vertex_position;
  normal = vertex_normal;
  // Keep projection deterministic; material output is the only variable.
  gl_Position = vec4(vertex_position.xy * 0.75, 0.5, 1.0);
}
