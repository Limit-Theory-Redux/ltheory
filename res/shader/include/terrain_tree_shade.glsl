#ifndef include_terrain_tree_shade
#define include_terrain_tree_shade

/* -- The shade trees cast on the ground they stand on (`TerrainTrees`) -----------------------------------
   For a pixel of a terrain patch: the trees in the cells from it toward the star, read from the atlas they share with
   the rocks (gen/terrain_trees), each crown taken for a ball drawn out as tall as it is. Past where they are drawn, and
   past the tile their patch has, the wood's mean shade stands for them.
   Fragment stage, on the terrain's mesh (vertex/terrain), whose drawUser[0].z holds over its lowest 8 bits (the
   rocks') the slot of the patch's trees in the atlas plus 1 (0: none), and 200 times the patch's place in the 16 x 16
   finest patches their tile lies on.
----------------------------------------------------------------------------- */

#include terrain_rock_shade
#include terrain_tree_shape

const int kTreeCells = 64;       // as TerrainTrees.lua's trees
const int kTreeOver = 16;
const int kTreeBorder = 8;
const float kTreeFar = 900.0;    // how far they are drawn (metres)
const float kShrubFar = 150.0;   // and the shrubs

// The share of the trees (x) and of the shrubs (y) `distM` metres from the eye that are drawn as such.
vec2 treesDrawn(float distM) {
  if ((int(drawUser[0].z + 0.5) >> 8) % 200 == 0) return vec2(0.0);
  return vec2(1.0 - smoothstep(0.75, 1.0, distM / kTreeFar), 1.0 - smoothstep(0.75, 1.0, distM / kShrubFar));
}

// What the trees leave of the star's light on the ground, `mean` where they are not found one by one. Arguments as
// `rockShade`'s.
float treeShade(vec2 grid, vec3 n, vec3 toStar, float radiusM, float distM, float footM, float mean) {
  int trees = int(drawUser[0].z + 0.5) >> 8;
  float near = 1.0 - smoothstep(0.35, 0.6, distM / kTreeFar);
  if (trees % 200 == 0 || near <= 0.0) return mean;
  GroundGrid r = groundGrid(n, toStar, radiusM);
  if (r.high <= 0.02) return mean;
  int slot = trees % 200 - 1, at = trees / 200;
  int wide = kTreeOver >> int(drawUser[0].w + 0.5);
  float perCell = float(kTreeCells) / (drawUser[1].z * float(wide));
  vec2 here = (vec2(at % kTreeOver, at / kTreeOver) * drawUser[1].z + grid) * perCell;
  ivec2 origin0 = ivec2(slot % kRockPerRow, slot / kRockPerRow) * kRockTile + ivec2(kTreeBorder);
  // From cell to cell toward the star, as far as the tallest trees' shade reaches, the nearer of the cells aside too.
  vec2 way = r.way * perCell;
  float pace = max(length(way), 1e-6);
  vec2 ahead = way / pace;
  float reach = ceil(30.0 * pace / r.high) + 1.0;
  int steps = int(clamp(reach, 2.0, 7.0));
  // What stands farther off than is looked for shades it on the whole.
  float left = mix(mean, 1.0, min(float(steps) / reach, 1.0));
  for (int i = 0; i < steps; ++i) {
    vec2 p = here + ahead * float(i);
    ivec2 cell = ivec2(floor(p));
    vec2 f = p - vec2(cell) - 0.5;
    ivec2 aside = abs(ahead.x) > abs(ahead.y) ? ivec2(0, f.y < 0.0 ? -1 : 1) : ivec2(f.x < 0.0 ? -1 : 1, 0);
    for (int k = 0; k < 2; ++k) {
      ivec2 c = cell + k * aside;
      vec4 tree = texelFetch(rockAtlas, origin0 + c, 0);
      if (tree.z <= 0.0) continue;
      TreeKind kind = treeUnpack(tree.w);
      vec3 crown = treeCrown(kind.kind, tree.z);
      vec2 off = (vec2(c) + tree.xy - here) / perCell;
      vec3 d = off.x * r.alongX + off.y * r.alongY;
      d += r.up * (crown.z - dot(d, r.rise));
      // The crown rounded: heights drawn in until it is a ball.
      float squeeze = crown.x / crown.y - 1.0;
      d += r.up * (dot(d, r.up) * squeeze);
      vec3 L = normalize(toStar + r.up * (r.high * squeeze));
      float along = dot(d, L);
      if (along <= 0.0) continue;
      float radius = (kind.kind == kTreeConifer ? 0.8 : 0.95) * crown.x;
      float blur = 0.25 * radius + 0.006 * along + 0.5 * footM;
      float dark = 1.0 - smoothstep(radius - blur, radius + blur, length(d - along * L));
      left *= 1.0 - dark * (kind.kind == kTreeConifer ? 0.85 : 0.85 - 0.45 * smoothstep(0.5, 1.0, kind.shed));
    }
  }
  return mix(mean, left, near);
}

#endif
