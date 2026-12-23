#ifndef include_terrain_place
#define include_terrain_place

#include math
#include terrain_grid

/* -- A terrain patch's vertices (`PlanetTerrain`) --------------------------------
   Where a patch's grid vertex lies, from its tile of the terrain atlas (gen/terrain_patch): its ground
   relative to the patch's centre on the sphere (planet radii), as the patch shows it and as its parent's
   footprint does, and the place between the two a morph gives. The DrawBlock's drawUser carries the
   patch, as vertex/terrain describes; vertex/terrain and vertex/terrain_shadow place their vertices alike.
----------------------------------------------------------------------------- */

#group 3
uniform sampler2D terrainAtlas;

const int kBorder = 2;

// The altitude the ground stops at: the sea's level (planet radii above the sphere), far below any ground on a
// world without a sea. The atlas keeps the sea floor beneath it.
#define terrainFloor (drawUser[6].w)

// The tile's texel for vertex `ij` as the atlas holds it (include/terrain_grid: y also carries the sky's share its
// ground sees and the water over it).
vec2 packedAt(ivec2 ij) {
  return texelFetch(terrainAtlas, ivec2(drawUser[1].xy) + ij + ivec2(kBorder), 0).xy;
}

// The same: x its ground's altitude, y how far it moves for the parent's footprint.
vec2 texelAt(ivec2 ij) {
  vec2 t = packedAt(ij);
  return vec2(t.x, terrainMorph(t.y));
}

// Vertex `ij`'s offset from the patch's centre on the sphere, and its direction.
vec3 offsetAt(ivec2 ij, out vec3 dir) {
  return terrainOffset(int(drawUser[4].w), drawUser[5].zw, drawUser[3].w, drawUser[1].z, ij, dir);
}

// The ground at vertex `ij` relative to the patch's centre on the sphere (planet radii), as the patch
// shows it (x) and as its parent's footprint does (y), for an even vertex.
// The ground's altitude at vertex `ij` for the patch's own footprint (planet radii), the sea's level over the sea.
float groundAltitude(ivec2 ij) {
  return max(texelAt(ij).x, terrainFloor);
}

void groundAt(ivec2 ij, out vec3 fine, out vec3 coarse) {
  vec3 dir;
  vec3 d = offsetAt(ij, dir);
  vec2 t = texelAt(ij);
  fine = d + dir * max(t.x, terrainFloor);
  coarse = d + dir * max(t.x + t.y, terrainFloor);
}

vec3 coarseEven(ivec2 ij) {
  vec3 fine, coarse;
  groundAt(ij, fine, coarse);
  return coarse;
}

// The parent's ground at any vertex: an even one's own, between two (an edge) or along the diagonal
// (the parent's quads are split from their first corner to their last) for the others.
vec3 coarseAt(ivec2 ij) {
  bool ox = (ij.x & 1) != 0, oy = (ij.y & 1) != 0;
  if (!ox && !oy) return coarseEven(ij);
  ivec2 s = ivec2(ox ? 1 : 0, oy ? 1 : 0);
  return 0.5 * (coarseEven(ij - s) + coarseEven(ij + s));
}

vec3 placeAt(ivec2 ij, float morph) {
  vec3 fine, coarse;
  groundAt(ij, fine, coarse);
  return mix(fine, coarseAt(ij), morph);
}

// How far a vertex whose parent's ground is `coarse` has moved there, by its distance from the eye: the same for
// both patches at an edge.
float morphAt(vec3 coarse) {
  float dist = length(drawUser[3].xyz + mat3(mWorld) * coarse);
  return saturate((dist - drawUser[2].z) / max(drawUser[2].w - drawUser[2].z, 1e-9));
}

vec3 drawnAt(ivec2 ij) {
  vec3 fine, coarse;
  groundAt(ij, fine, coarse);
  coarse = coarseAt(ij);
  return mix(fine, coarse, morphAt(coarse));
}

// The ground drawn at the place `g` over the grid (vertices), on the triangle there: its quads are split from
// their first corner to their last.
vec3 drawnGround(vec2 g) {
  ivec2 ij = ivec2(clamp(floor(g), vec2(0.0), vec2(drawUser[1].z - 1.0)));
  vec2 f = g - vec2(ij);
  vec3 first = drawnAt(ij), last = drawnAt(ij + ivec2(1));
  vec3 side = drawnAt(ij + (f.x > f.y ? ivec2(1, 0) : ivec2(0, 1)));
  return first * (1.0 - max(f.x, f.y)) + last * min(f.x, f.y) + side * abs(f.x - f.y);
}

#endif
