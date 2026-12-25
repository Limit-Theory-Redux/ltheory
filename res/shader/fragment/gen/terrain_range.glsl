#include fragment

// The altitudes a terrain patch spans (`PlanetTerrain`): one texel per tile of the terrain atlas, x the
// lowest and y the highest ground over its (n + 1) x (n + 1) vertices (planet radii above the sphere), for
// the patch's bounds: how near the eye it is and whether it is in view. z and w how far the ground lies at most from
// the same patch drawn with every 2nd and every 4th vertex (planet radii), for how coarse a grid shows it as well.

#group 2
layout(std140) uniform Params {
  vec4 tile;    // x, y: the tile's first texel in the atlas (its border's); z: n; w: the altitude the ground
                // stops at (the sea's level; the atlas keeps the sea floor beneath it)
};

#group 3
uniform sampler2D terrainAtlas;

const int kBorder = 2;

ivec2 origin;

float altitudeAt(ivec2 ij) {
  return max(texelFetch(terrainAtlas, origin + ij, 0).x, tile.w);
}

// The altitude at vertex `ij` of the grid of every `step`th vertex: its quads are split from their first corner to
// their last (`PlanetTerrain`'s grids).
float coarserAt(ivec2 ij, int step) {
  ivec2 cell = min(ij / step, ivec2(int(tile.z) / step - 1)) * step;
  vec2 f = vec2(ij - cell) / float(step);
  float side = altitudeAt(cell + (f.x > f.y ? ivec2(step, 0) : ivec2(0, step)));
  return altitudeAt(cell) * (1.0 - max(f.x, f.y)) + side * abs(f.x - f.y) + altitudeAt(cell + step) * min(f.x, f.y);
}

void main() {
  origin = ivec2(tile.xy) + ivec2(kBorder);
  int n = int(tile.z);
  float lo = 1e30, hi = -1e30;
  vec2 off = vec2(0.0);
  for (int j = 0; j <= n; ++j) {
    for (int i = 0; i <= n; ++i) {
      float altitude = altitudeAt(ivec2(i, j));
      lo = min(lo, altitude);
      hi = max(hi, altitude);
      off = max(off, abs(altitude - vec2(coarserAt(ivec2(i, j), 2), coarserAt(ivec2(i, j), 4))));
    }
  }
  outColor = vec4(lo, hi, off);
}
