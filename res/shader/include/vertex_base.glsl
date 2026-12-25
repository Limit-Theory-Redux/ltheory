/* -- Vertex stage common code -----------------------------------------------------
   Attributes, varyings, `VS_BEGIN`/`VS_END` and the scene's depth. Included
   by `vertex.glsl` (per-draw `mWorld`/`mWorldIT` as loose uniforms) and by
   `vertex_scene.glsl` (the same two matrices from the group-2 `DrawBlock`).
   Needs `common` (for `sceneNear`) and `view_block` included first.
----------------------------------------------------------------------------- */

#include scene_depth

in vec3 vertex_position;
in vec3 vertex_normal;
in vec2 vertex_uv;
in vec3 vertex_color;

out vec2 uv;
out vec3 pos;
out vec3 normal;
out vec3 vertNormal;
out vec3 vertPos;

#define VS_BEGIN                                                               \
  uv = vertex_uv;                                                              \
  vertPos = vertex_position;                                                   \
  vertNormal = vertex_normal;                                                  \

#define VS_END                                                                 \
  gl_Position = sceneDepth(gl_Position);
