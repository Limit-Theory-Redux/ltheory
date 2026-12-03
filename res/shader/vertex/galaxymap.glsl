#include common
#include view_block
#include vertex_base

/* The galaxy map (`UI/GalaxyMap`) as meshes: the turn, tilt, fit and depth of
   `GalaxyMap:projector` done here, so the meshes are built once and drawn each
   frame with new parameters. `mode.x` says what a mesh holds:

   0 links (lines): position in galaxy units, color in the normal, alpha in uv.x.
   1 dots and 2 their halos (quads): position in galaxy units, color in the
     normal, uv packs the quad corner (0/1) with the density (uv.x = corner +
     2 * round(density * 255)) and the size scale (uv.y = corner + 2 *
     round(scale * 64)).
   3 the backdrop's clouds (fans): position.xy the cloud's middle in box units,
     position.z the alpha, uv the offset from the middle in units of the box's
     larger side, color in the normal. The alpha is interpolated (smooth
     gradients). */

flat out vec4 imm_color;
out float map_alpha;

#group 2
layout(std140) uniform Params {
  vec4 rot;   // cos yaw, sin yaw, cos tilt, sin tilt
  vec4 fit;   // centre u, centre v (turned units), pixels a unit, height stretch
  vec4 box;   // the box's centre x, y (pixels), the viewport's width, height
  vec4 area;  // mode 3: the box's x, y, width, height (pixels); modes 1 and 2: z the quads' padding (pixels)
  vec4 mode;  // x: what the mesh holds, y: 1 to turn and tilt, z: depth scale, w: alpha scale
  vec4 dots;  // x: size (pixels), y: 1 to size by density and nearness, z: alpha base, w: alpha by density
};

void main() {
  uv = vertex_uv;
  vec2 screen;
  float alpha = mode.w;
  if (mode.x > 2.5) {
    float side = max(area.z, area.w);
    screen = area.xy + vertex_position.xy * area.zw + vertex_uv * side;
    imm_color = vec4(vertex_normal, 1.0);
    alpha *= vertex_position.z;
  } else {
    vec3 p = vertex_position;
    float u = p.x, v = p.y, depth = 0.0;
    if (mode.y > 0.5) {
      float z = p.z * fit.w;
      float tu = p.x * rot.x - p.y * rot.y;
      float tv = p.x * rot.y + p.y * rot.x;
      u = tu;
      v = tv * rot.z + z * rot.w;
      depth = (z * rot.z - tv * rot.w) * mode.z;
    }
    screen = vec2(box.x + (u - fit.x) * fit.z, box.y - (v - fit.y) * fit.z);
    imm_color = vec4(vertex_normal, 1.0);
    if (mode.x < 0.5) {
      alpha *= vertex_uv.x;
    } else {
      float cornerX = mod(vertex_uv.x, 2.0);
      float cornerY = mod(vertex_uv.y, 2.0);
      float density = floor(vertex_uv.x / 2.0) / 255.0;
      float scale = floor(vertex_uv.y / 2.0) / 64.0;
      float size = dots.x * scale;
      if (dots.y > 0.5) size *= (0.7 + 0.6 * density) * (1.0 + 0.9 * depth);
      size += area.z;
      screen += (vec2(cornerX, cornerY) - 0.5) * 2.0 * size;
      uv = vec2(cornerX, cornerY);
      alpha *= dots.z + dots.w * density;
    }
  }
  map_alpha = alpha;
  vec2 ndc = (screen / box.zw) * 2.0 - 1.0;
  ndc.y = -ndc.y;
  gl_Position = vec4(ndc, 0.0, 1.0);
}
