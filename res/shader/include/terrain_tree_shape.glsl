#ifndef include_terrain_tree_shape
#define include_terrain_tree_shape

/* -- The trees and shrubs on a planet's terrain, as their atlas's texels hold them (gen/terrain_trees) -------------
   A texel: xy its place in its cell (0..1), z its height (metres; 0 none), w (`treePack`) its kind, how far it has
   shed its leaves, how dense the wood round it is and the snow lying there.
---------------------------------------------------------------------------------- */

#include math

const int kTreeBroad = 0;     // a rounded crown
const int kTreeConifer = 1;   // a cone
const int kTreeUmbrella = 2;  // a flat top, high on its trunk
const int kTreeShrub = 3;     // a crown on the ground

struct TreeKind {
  int kind;
  float shed;   // its leaves: 0 green, 0.5 turned, 1 shed
  float dense;  // how closed the wood round it is (0..1)
  float snow;   // the snow lying there: its depth (metres) over itself and half a metre (0..1)
};

float treePack(TreeKind t) {
  return float(t.kind) * 512.0 + floor(saturate(t.shed) * 7.0 + 0.5) * 64.0 + floor(saturate(t.dense) * 7.0 + 0.5) * 8.0
       + floor(saturate(t.snow) * 7.0 + 0.5);
}

TreeKind treeUnpack(float w) {
  int k = int(w + 0.5);
  return TreeKind(k / 512, float((k / 64) % 8) / 7.0, float((k / 8) % 8) / 7.0, float(k % 8) / 7.0);
}

// The crown of a tree `height` high: x its half breadth, y its half height, z its middle's height over the ground
// (metres).
vec3 treeCrown(int kind, float height) {
  if (kind == kTreeConifer) return vec3(0.12 * height + 0.9, 0.46 * height, 0.54 * height);
  if (kind == kTreeUmbrella) return vec3(0.3 * height + 0.4, 0.14 * height, 0.84 * height);
  if (kind == kTreeShrub) return vec3(0.6 * height, 0.5 * height, 0.45 * height);
  return vec3(0.18 * height + 1.1, 0.34 * height, 0.66 * height);
}

#endif
