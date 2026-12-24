#ifndef include_terrain_tree_shape
#define include_terrain_tree_shape

/* -- The trees and shrubs on a planet's terrain, as their atlas's texels hold them (gen/terrain_trees) -------------
   A texel: xy its place in its cell (0..1), z its height (metres; 0 none), w (`treePack`) its kind, how far it has
   shed its leaves, how dense the wood round it is and the snow lying there.
---------------------------------------------------------------------------------- */

#include math

// As `TreeGrowth.KINDS`.
const int kTreeBroad = 0;     // a rounded crown
const int kTreeTall = 1;      // a crown high on its trunk, a warm wet forest's
const int kTreeSpruce = 2;    // a cone to the ground
const int kTreePine = 3;      // needles high on a bare trunk
const int kTreeUmbrella = 4;  // a flat top
const int kTreeBush = 5;      // broad leaves from the ground
const int kTreeScrub = 6;     // a dry land's, small leaves
const int kTreeFern = 7;

struct TreeKind {
  int kind;
  float shed;   // its leaves: 0 green, 0.5 turned, 1 shed (by thirds)
  float dense;  // how closed the wood round it is (0..1)
  float snow;   // the snow lying there: its depth (metres) over itself and half a metre (0..1)
};

bool treeNeedles(int kind) { return kind == kTreeSpruce || kind == kTreePine; }
bool treeShrub(int kind) { return kind >= kTreeBush; }

float treePack(TreeKind t) {
  return float(t.kind) * 256.0 + floor(saturate(t.shed) * 3.0 + 0.5) * 64.0 + floor(saturate(t.dense) * 7.0 + 0.5) * 8.0
       + floor(saturate(t.snow) * 7.0 + 0.5);
}

TreeKind treeUnpack(float w) {
  int k = int(w + 0.5);
  return TreeKind(k / 256, float((k / 64) % 4) / 3.0, float((k / 8) % 8) / 7.0, float(k % 8) / 7.0);
}

// The crown of a tree `height` high, about as `TreeGrowth` grows its kind: x its half breadth, y its half height, z its
// middle's height over the ground (metres).
vec3 treeCrown(int kind, float height) {
  vec3 c = kind == kTreeBroad ? vec3(0.31, 0.37, 0.62) : kind == kTreeTall ? vec3(0.3, 0.25, 0.74)
         : kind == kTreeSpruce ? vec3(0.17, 0.47, 0.52) : kind == kTreePine ? vec3(0.21, 0.27, 0.73)
         : kind == kTreeUmbrella ? vec3(0.48, 0.14, 0.82) : kind == kTreeFern ? vec3(0.75, 0.4, 0.4)
                                                          : vec3(0.65, 0.5, 0.5);
  return c * height;
}

#endif
