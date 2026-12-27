#ifndef include_terrain_rock_shade
#define include_terrain_rock_shade

/* -- The shade loose rocks cast on the ground they lie on (`TerrainRocks`) ------------------------------
   For a pixel of a terrain patch: the rocks of each size in the cells round it, read from the rock atlas
   (gen/terrain_rocks), each taken for a ball flattened as a rock is, standing on the plane of the ground at the
   pixel. A shadow so has its rock's own size however small it is, where a texel of the star's shadow map spans
   several rocks.
   Fragment stage, on the terrain's mesh (vertex/terrain), whose drawUser[0] holds as well:
     y  the slots of the patch's rocks in the atlas by size, each plus 1 (0: none), in base 200
     z  the patch's place in the patches the larger two sizes lie on: x and y in the second's (0..1), then in the
        third's (0..7), as bits 0, 1, 2..4 and 5..7; over those the trees' (include/terrain_tree_shade).
        A whole number up to 2^24, read as it is: past 2^23 a float has no halves, and adding one would round it up
     w  how many levels the patch is above the finest
----------------------------------------------------------------------------- */

#include terrain_grid

#group 3
uniform sampler2D rockAtlas;

// By size (as TerrainRocks.lua's TIERS): the cells a side, the finest patches a side of the patch they lie on,
// their largest (metres) and how far they are drawn (metres).
const ivec3 kRockCells = ivec3(48, 32, 24);
const ivec3 kRockOver = ivec3(1, 2, 8);
const vec3 kRockMost = vec3(0.35, 1.0, 5.0);
const vec3 kRockFar = vec3(55.0, 160.0, 650.0);
const int kRockTile = 80;     // the atlas's tile (texels), a border of the neighbours' rocks round it; its tiles a row
const int kRockPerRow = 12;
const float kRockFlat = 0.75; // a rock's height over its breadth, as its shade has it

// How the ground at a pixel lies on its patch's grid and to the star.
struct GroundGrid {
  vec3 up;
  float high;          // the sine of the star's elevation
  vec3 alongX, alongY; // how the ground runs along the grid (metres a vertex)
  vec2 way;            // the grid's place along the star's way over the ground (vertices a metre of the way)
  vec3 rise;           // the ground's rise along its plane
};

// The patch's grid where the ground's plane faces `n` (planet frame), the star toward `toStar`.
GroundGrid groundGrid(vec3 n, vec3 toStar, float radiusM) {
  GroundGrid r;
  float step = drawUser[3].w;
  int face = int(drawUser[4].w);
  vec3 up = normalize(drawUser[4].xyz);
  r.up = up;
  r.high = dot(toStar, up);
  vec3 look = kTerrainFaceLook[face], down = -kTerrainFaceUp[face], right = cross(-down, look);
  float ahead = dot(up, look), metres = ahead * step * radiusM;
  r.alongX = (right - up * dot(up, right)) * metres;
  r.alongY = (down - up * dot(up, down)) * metres;
  vec3 over = toStar - up * r.high;
  r.way = (vec2(dot(over, right), dot(over, down)) - vec2(dot(up, right), dot(up, down)) / ahead * dot(over, look))
        / metres;
  r.rise = n / max(dot(n, up), 0.3);
  return r;
}

// What the rocks leave of the light on ground whose plane faces `n` and whose bumps face `turned` (planet frame),
// `grid` its place over the patch's vertices: x of the star's (toward `toStar`), y of the sky's. `distM` how far the
// eye is, `footM` a pixel's size over the ground there (metres).
vec2 rockShade(vec2 grid, vec3 n, vec3 turned, vec3 toStar, float radiusM, float distM, float footM) {
  vec2 left = vec2(1.0);
  int slots = int(drawUser[0].y + 0.5);
  if (slots == 0) return left;
  int places = int(drawUser[0].z) & 255;
  int finest = 1 << int(drawUser[0].w + 0.5);
  float quads = drawUser[1].z;
  GroundGrid r = groundGrid(n, toStar, radiusM);
  vec3 up = r.up;
  float high = r.high;
  // The ball rounded: heights stretched until a rock is as high as it is broad.
  float stretch = 1.0 / kRockFlat - 1.0;
  vec3 L = normalize(toStar + up * (high * stretch));
  float pixelM = distM * 2.0 / (mProj[1][1] * ubo_viewport.w);
  for (int k = 0; k < 3; ++k) {
    int slot = slots % 200 - 1;
    slots /= 200;
    float near = 1.0 - smoothstep(0.5, 0.75, distM / kRockFar[k]);
    if (slot < 0 || near <= 0.0) continue;
    int wide = kRockOver[k] / finest, cells = kRockCells[k];
    ivec2 place = k == 0 ? ivec2(0) : k == 1 ? ivec2(places & 1, places >> 1 & 1)
                                             : ivec2(places >> 2 & 7, places >> 5 & 7);
    float perCell = float(cells) / (quads * float(wide));
    vec2 here = (vec2(place) * quads + grid) * perCell;
    // The four cells about halfway along the largest rock's shadow. A rock's shade fades out before its cell is no
    // longer one of them, so none ends in a straight line.
    vec2 reach = r.way * (kRockMost[k] * kRockFlat / max(high, 0.05) * perCell);
    vec2 middle = here + 0.5 * reach / max(length(reach), 1.0) - 0.5;
    ivec2 first = ivec2(floor(middle));
    ivec2 origin0 = ivec2(slot % kRockPerRow, slot / kRockPerRow) * kRockTile + ivec2(1);
    for (int i = 0; i < 4; ++i) {
      ivec2 cell = first + ivec2(i & 1, i >> 1);
      if (any(lessThan(cell, ivec2(-1))) || any(greaterThan(cell, ivec2(cells)))) continue;
      vec4 rock = texelFetch(rockAtlas, origin0 + cell, 0);
      // As large as it is drawn: it shrinks away as it comes to span a couple of pixels (include/terrain_rock).
      float size = rock.z * smoothstep(2.0, 5.0, rock.z / max(pixelM, 1e-6));
      if (size <= 0.0) continue;
      float radius = 0.55 * size;
      vec2 off = (vec2(cell) + rock.xy - here) / perCell;
      vec3 d = off.x * r.alongX + off.y * r.alongY;
      d += up * (0.2 * size - dot(d, r.rise));
      d += up * (dot(d, up) * stretch);
      float far2 = max(dot(d, d), 1e-6);
      float along = dot(d, L);
      if (along > 0.0) {
        float blur = 0.12 * radius + 0.006 * along + 0.5 * footM;
        float dark = 1.0 - smoothstep(radius - blur, radius + blur, length(d - along * L));
        vec2 aside = abs(vec2(cell) - middle);
        dark *= 1.0 - smoothstep(0.8, 1.0, max(aside.x, aside.y));
        left.x = min(left.x, 1.0 - near * dark);
      }
      left.y *= 1.0 - near * max(dot(turned, d) / sqrt(far2), 0.0) * min(radius * radius / far2, 1.0);
    }
  }
  return left;
}

#endif
