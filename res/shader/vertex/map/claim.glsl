#include common
#include map_params

/* Territory claims (`Modules/Map/Render/MapRenderer`), drawn once a style change into a top-down
   texture of the galactic plane, `mapScale.w` light years each way from the galaxy's centre: a disc
   per claiming system (texels i*2, i*2+1: x, z, radius, claims; colour). The fragment's depth is its
   distance from its system, so the nearest system takes each texel: cells split between neighbours,
   rounded where a claim runs out. */

in vec3 vertex_position;
in vec3 vertex_normal;
in vec2 vertex_uv;
layout(location = 10) in uint instanceIndex;

out vec2 vQuad;
flat out vec4 vColor;

#group 2
uniform sampler2D claimData;

void main() {
  int b = int(instanceIndex) * 2;
  vec4 p = texelFetch(claimData, mapTexel(b), 0);
  vec4 c = texelFetch(claimData, mapTexel(b + 1), 0);
  if (p.w <= 0.0) {
    gl_Position = MAP_CULLED;
    return;
  }
  vec2 corner = vertex_uv * 2.0 - 1.0;
  vec2 xz = p.xy + corner * p.z;
  // Texture passes put row 0 at the bottom (NDC y = -1), the way the floor and volumes read it
  // (row 0 at the far side, z = +extent): so +z goes to -y.
  gl_Position = vec4(xz.x / mapScale.w, -xz.y / mapScale.w, 0.5, 1.0);
  vQuad = corner;
  vColor = c;
}
