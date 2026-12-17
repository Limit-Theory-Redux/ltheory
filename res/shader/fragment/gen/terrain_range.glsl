#include fragment

// The altitudes a terrain patch spans (`PlanetTerrain`): one texel per tile of the terrain atlas, x the
// lowest and y the highest ground over its (n + 1) x (n + 1) vertices (planet radii above the sphere), for
// the patch's bounds: how near the eye it is and whether it is in view.

#group 2
layout(std140) uniform Params {
  vec4 tile;    // x, y: the tile's first texel in the atlas (its border's); z: n; w: the altitude the ground
                // stops at (the sea's level; the atlas keeps the sea floor beneath it)
};

#group 3
uniform sampler2D terrainAtlas;

const int kBorder = 2;

void main() {
  ivec2 origin = ivec2(tile.xy) + ivec2(kBorder);
  int n = int(tile.z);
  float lo = 1e30, hi = -1e30;
  for (int j = 0; j <= n; ++j) {
    for (int i = 0; i <= n; ++i) {
      float altitude = max(texelFetch(terrainAtlas, origin + ivec2(i, j), 0).x, tile.w);
      lo = min(lo, altitude);
      hi = max(hi, altitude);
    }
  }
  outColor = vec4(lo, hi, 0.0, 1.0);
}
