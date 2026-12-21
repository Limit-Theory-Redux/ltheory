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
     direction from it and the centre, precisely); a skirt's is its edge vertex's.
   - `uv.x` how hollow the ground is: its altitude below its neighbours' mean, over their spacing; `uv.y` the
     sea's depth over the vertex (planet radii), from the sea floor the atlas keeps.
   - `vertNormal.yz` the vertex's place in the grid, for the rocks' shade (include/terrain_rock_shade).
   - `vertNormal.x` the sky's share the ground sees past the terrain round it (gen/terrain_sky); the material
     reads no other normal from the vertex.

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
                  y: the planet's radius in metres (the ground's real sizes); z, w: the grid's first vertex
                  over the face
     drawUser[6]  xyz: the centre's direction's low part (`PlanetPoint`); w: the altitude the ground stops
                  at (the sea's level, planet radii)
----------------------------------------------------------------------------- */

#include vertex_scene
#include terrain_place

out vec3 objPos;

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
  // The place relative to the patch's centre: the material builds its precise direction from it. A skirt's
  // vertex is shaded as the edge it hangs from, so a crack between patches shows the same ground.
  vertPos = local;
  if (vertex_normal.x > 0.5) local -= dir * drawUser[1].w;
  objPos = drawUser[4].xyz + local;
  // How hollow the ground is here: its altitude below its neighbours' mean, over the vertices' spacing
  // (> 0 in hollows, < 0 on crests), for the material's cavity shade.
  float lap = 0.25 * (groundAltitude(ij + ivec2(1, 0)) + groundAltitude(ij - ivec2(1, 0))
                      + groundAltitude(ij + ivec2(0, 1)) + groundAltitude(ij - ivec2(0, 1))) - groundAltitude(ij);
  vec2 t = texelAt(ij);
  float seaDepth = max(terrainFloor - mix(t.x, t.x + t.y, morph), 0.0);
  uv = vec2(lap / max(length(dx) * 0.5, 1e-12), seaDepth);
  vertNormal = vec3(skyShareAt(ij), vertex_uv);
  normal = normalize(mat3(mWorldIT) * nLocal);
  pos = centre + toWorld * local;
  gl_Position = mProj * (mView * vec4(pos, 1.0));
  VS_END
}
