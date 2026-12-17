/* -- A planet's terrain patch (`PlanetTerrain`) ---------------------------------
   One patch of the terrain's quadtree, drawn with the planet's own surface material: the shared grid mesh
   (`vertex_uv` its vertex's place in the grid, `vertex_normal.x` 1 on the skirt) moved to the ground its
   tile of the terrain atlas holds (gen/terrain_patch).

   - Place: the patch's centre relative to the eye (from double precision on the CPU) plus the vertex's
     offset from it, which is small: no precision is lost on a planet's scale.
   - Morph (CDLOD): across the last part of its level's range a vertex moves to where its parent patch
     has the ground, its own grid's even vertices to their parent footprint, the odd ones onto the parent's
     edges and diagonals between them, so a patch meets a coarser neighbour without a crack or a pop.
   - Skirt: the edge's vertices again, lowered, so what a morph leaves open never shows the sky.
   - Normal: from the morphed neighbours' places.
   - `vertPos` is the place relative to the patch's centre (the material's terrain mode builds the
     direction from it and the centre, precisely).

   The group-2 DrawBlock is the planet's (its world matrix, scale and cloud time), with:
     drawUser[1]  x, y: the tile's first texel in the atlas; z: n (the grid's quads a side); w: the skirt's
                  depth (planet radii)
     drawUser[2]  x: 1 (terrain); y: the vertices' spacing (radians); z, w: where the morph starts and
                  ends (distance from the eye, world units)
     drawUser[3]  xyz: the patch's centre on the sphere relative to the eye (world units); w: the step
                  between vertices over the face
     drawUser[4]  xyz: the centre's direction in the planet's frame (`PlanetPoint`'s high part); w: the
                  face (0..5)
     drawUser[5]  x: the geometry's relief (planet radii per unit of height, for the shading's detail);
                  z, w: the grid's first vertex over the face
     drawUser[6]  xyz: the centre's direction's low part (`PlanetPoint`)
----------------------------------------------------------------------------- */

#include vertex_scene
#include math
#include terrain_grid

#group 3
uniform sampler2D terrainAtlas;

out vec3 objPos;

const int kBorder = 2;

// The tile's texel for vertex `ij`: x its ground's altitude, y how far it moves for the parent's footprint.
vec2 texelAt(ivec2 ij) {
  return texelFetch(terrainAtlas, ivec2(drawUser[1].xy) + ij + ivec2(kBorder), 0).xy;
}

// Vertex `ij`'s offset from the patch's centre on the sphere, and its direction.
vec3 offsetAt(ivec2 ij, out vec3 dir) {
  return terrainOffset(int(drawUser[4].w), drawUser[5].zw, drawUser[3].w, drawUser[1].z, ij, dir);
}

// The ground at vertex `ij` relative to the patch's centre on the sphere (planet radii), as the patch
// shows it (x) and as its parent's footprint does (y), for an even vertex.
void groundAt(ivec2 ij, out vec3 fine, out vec3 coarse) {
  vec3 dir;
  vec3 d = offsetAt(ij, dir);
  vec2 t = texelAt(ij);
  fine = d + dir * t.x;
  coarse = d + dir * (t.x + t.y);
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

void main() {
  VS_BEGIN
  ivec2 ij = ivec2(vertex_uv + 0.5);
  mat3 toWorld = mat3(mWorld);
  vec3 centre = drawUser[3].xyz;

  // The morph by the distance to the parent's ground there (the same for both patches at an edge).
  vec3 coarse = coarseAt(ij);
  float dist = length(centre + toWorld * coarse);
  float morph = saturate((dist - drawUser[2].z) / max(drawUser[2].w - drawUser[2].z, 1e-9));

  vec3 dir, fine, unused;
  offsetAt(ij, dir);
  groundAt(ij, fine, unused);
  vec3 local = mix(fine, coarse, morph);
  vec3 dx = placeAt(ij + ivec2(1, 0), morph) - placeAt(ij - ivec2(1, 0), morph);
  vec3 dy = placeAt(ij + ivec2(0, 1), morph) - placeAt(ij - ivec2(0, 1), morph);
  // The grid's x runs along the face's right, its y down the face's up: dy x dx points outward.
  vec3 nLocal = normalize(cross(dy, dx));
  if (dot(nLocal, dir) < 0.0) nLocal = -nLocal;
  if (vertex_normal.x > 0.5) local -= dir * drawUser[1].w;

  objPos = drawUser[4].xyz + local;
  // The place relative to the patch's centre: the material builds its precise direction from it.
  vertPos = local;
  vertNormal = nLocal;
  normal = normalize(mat3(mWorldIT) * nLocal);
  pos = centre + toWorld * local;
  gl_Position = mProj * (mView * vec4(pos, 1.0));
  VS_END
}
