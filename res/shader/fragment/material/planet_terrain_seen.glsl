/* -- Which of a planet's terrain a pixel shows ------------------------------------------
   The terrain's first pass (`PlanetTerrain.see`): its patches with this in place of their surface, so a pixel the
   ground covers with many small triangles costs next to nothing here. material/planet_terrain then shades each pixel
   once. x: the patch's row in the terrain's texture of patches, from 1 on (0: no terrain); y: how far from the eye it is.
----------------------------------------------------------------------------- */

#include fragment
#include draw_block

void main() {
  outColor = vec4(drawUser[0].y, length(pos - eye), 0.0, 0.0);
}
