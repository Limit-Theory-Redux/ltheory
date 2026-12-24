#include fragment

// A terrain patch's finished tile (gen/terrain_sky), copied into its slot of the terrain atlas (`PlanetTerrain`):
// its altitudes and morphs texel for texel, and the share of the sky it keeps for its children into the same
// place of the carry texture (read by gen/terrain_sky alone).

#group 2
layout(std140) uniform Params {
  vec4 tile;  // x, y: the made tile's first texel; z, w: the slot's first texel in the atlas
};

#group 3
uniform sampler2D source;

layout(location = 1) out vec4 outCarry;

void main() {
  vec4 t = texelFetch(source, ivec2(tile.xy) + ivec2(gl_FragCoord.xy) - ivec2(tile.zw), 0);
  outColor = vec4(t.xy, 0.0, 0.0);
  outCarry = vec4(t.z);
}
