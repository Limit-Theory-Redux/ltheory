#include common
#include view_block
#include vertex_base

/* The HUD's holograms (`Render/Hologram.lua`): a mesh seen by the hologram's
   own camera, drawn into the hologram's texture. `holoMvp` takes the mesh's
   points to the texture's clip space. Depth is not used: the faces, front and
   back, and the edges add up, so the hologram looks see-through. */

/* Varyings (no comment after a declaration: the shader adapter only reads
   lines that end in their semicolon): the point in the mesh's space; the
   camera in the mesh's space and the hit flash; the rim colour and 0 for
   faces, 1 for edges; the fill colour and the gain. */
out vec3 holoObj;
flat out vec4 holoEye;
flat out vec4 holoRim;
flat out vec4 holoFill;

#group 2
layout(std140) uniform Params {
  mat4 holoMvp;
  vec4 eyeFlash; // xyz: the camera in the mesh's space, w: the hit flash
  vec4 rim;      // rgb: the rim colour, a: 0 faces, 1 edges
  vec4 fill;     // rgb: the fill colour, a: the gain
};

void main() {
  uv = vertex_uv;
  normal = vertex_normal;
  holoObj = vertex_position;
  holoEye = eyeFlash;
  holoRim = rim;
  holoFill = fill;
  vec4 p = holoMvp * vec4(vertex_position, 1.0);
  // In the middle of the depth range: nothing is clipped by depth.
  gl_Position = vec4(p.xy, 0.0, p.w);
}
