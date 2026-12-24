#include common
#include view_block
#include scene_depth

/* The debug and backdrop vertex of the immediate batcher (`Imm3DVertex`):
   camera-relative position, uv and color, with the scene's depth. */

in vec3 vertex_position;
in vec2 vertex_uv;
in vec4 vertex_color;

out vec2 uv;
out vec3 pos;
flat out vec4 imm_color;

void main() {
  uv = vertex_uv;
  pos = vertex_position;
  imm_color = vertex_color;
  vec4 p = mProj * (mView * vec4(vertex_position, 1.0));
  gl_Position = sceneDepth(p);
}
