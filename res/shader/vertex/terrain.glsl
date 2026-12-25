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
   - Normal: none; the material finds the ground's slope by the pixel (include/terrain_slope).
   - `vertPos` is the place relative to the patch's centre (the material's terrain mode builds the
     direction from it and the centre, precisely); a skirt's is its edge vertex's.
   - `vertNormal.yz` the vertex's place in the grid, for what the material reads from the tile by the pixel: the
     ground's slope, hollows, water and sky (include/terrain_slope) and the rocks' shade (include/terrain_rock_shade).
   - The grid may be a coarser one, every 2nd or 4th vertex of the tile's, where that moves the ground by less than a
     pixel or so (`PlanetTerrain`): only the ground's shape depends on it, none of its shading.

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

  vec3 coarse = coarseAt(ij);
  float morph = morphAt(coarse);

  vec3 dir, fine, unused;
  offsetAt(ij, dir);
  groundAt(ij, fine, unused);
  vec3 local = mix(fine, coarse, morph);
  // The place relative to the patch's centre: the material builds its precise direction from it. A skirt's
  // vertex is shaded as the edge it hangs from, so a crack between patches shows the same ground.
  vertPos = local;
  if (vertex_normal.x > 0.5) local -= dir * drawUser[1].w;
  objPos = drawUser[4].xyz + local;
  uv = vec2(0.0);
  vertNormal = vec3(0.0, vertex_uv);
  normal = normalize(mat3(mWorldIT) * dir);
  pos = centre + toWorld * local;
  gl_Position = mProj * (mView * vec4(pos, 1.0));
  VS_END
}
