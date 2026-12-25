#ifndef include_tree_images
#define include_tree_images

/* -- The trees' pictures (`TreeImages`) ---------------------------------------------------------------
   Two textures: `treeLook` and `treeForm`, every value times the texel's coverage (so a coarser level is still their
   mean over what the tree covers).
   - `treeLook`: x its tone (0.5 the leaf's or the bark's own), y the share that is leaves, z the sky it sees, w its
     coverage.
   - `treeForm`: xyz its normal in the tree's space (0.5 + 0.5 n; as short, over many leaves, as they face many ways),
     w how near it lies to the view's side (0..1 over the ball round the tree).
   Each kind has kTreeViews x kTreeViews views of the ball it lies in, from directions over the upper half of an
   octahedron; under them lie the sprays its leaves are drawn with, their base at the middle of the lower edge.
   A tree's space: lengths in its height, y up, its foot at the origin, the ball's middle at half its height.
---------------------------------------------------------------------------------- */

const int kTreeViews = 8;
const int kTreeFrame = 128;     // a view's side (texels)
const int kSpraySide = 512;     // a spray's
const int kSprayRow = 2048;     // the first row of the sprays
const float kTreeFill = 0.92;   // how much of a view the ball fills
const float kTreeAtlasX = 4096.0, kTreeAtlasY = 2560.0;

// The direction `d` (toward the viewer) as a place over the views (0..kTreeViews - 1), one from beneath as from level.
vec2 treeViewAt(vec3 d) {
  d.y = max(d.y, 0.0);
  d /= abs(d.x) + d.y + abs(d.z);
  return (vec2(d.x + d.z, d.x - d.z) * 0.5 + 0.5) * float(kTreeViews - 1);
}

// The direction view `v` is seen from.
vec3 treeViewFrom(vec2 v) {
  vec2 e = v / float(kTreeViews - 1) * 2.0 - 1.0;
  vec2 p = 0.5 * vec2(e.x + e.y, e.x - e.y);
  return normalize(vec3(p.x, 1.0 - abs(p.x) - abs(p.y), p.y));
}

// A view's axes across and up.
void treeViewAxes(vec3 from, out vec3 across, out vec3 over) {
  across = normalize(cross(vec3(0.0, 1.0, 0.0), from));
  over = cross(from, across);
}

// View `v` of the kind `kind`: its first texel.
ivec2 treeViewOrigin(int kind, ivec2 v) {
  return ivec2(kind % 4, kind / 4) * (kTreeViews * kTreeFrame) + v * kTreeFrame;
}

// The place in the textures of `at` (-1..1 over the ball) in view `v`, `lod` levels down.
vec2 treeViewUv(int kind, vec2 v, vec2 at, float lod) {
  float edge = 0.5 * exp2(ceil(lod));
  vec2 t = clamp((at * kTreeFill * 0.5 + 0.5) * float(kTreeFrame), vec2(edge), vec2(float(kTreeFrame) - edge));
  return (vec2(treeViewOrigin(kind, ivec2(v + 0.5))) + t) / vec2(kTreeAtlasX, kTreeAtlasY);
}

// And of the corner `card` (-1..1) of a spray's picture.
vec2 sprayUv(int leaf, vec2 card) {
  return (vec2(float(leaf * kSpraySide), float(kSprayRow)) + (card * 0.49 + 0.5) * float(kSpraySide))
       / vec2(kTreeAtlasX, kTreeAtlasY);
}

#endif
