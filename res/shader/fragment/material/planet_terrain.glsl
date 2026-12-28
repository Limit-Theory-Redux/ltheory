/* -- A planet's terrain ---------------------------------------------------------------
   The ground of every patch of a planet, over the whole view: the patches were drawn before with no more than their
   row and their distance (material/planet_terrain_seen, `PlanetTerrain.see`), and this shades each pixel once. Shaded as
   the patches are drawn, a ground of triangles about a pixel large runs its surface several times a pixel: a GPU
   shades two by two pixels for every triangle that touches one of them.

   It draws one pixel of every two by two of the screen's (`drawUser[0].xy`), into targets half as wide and high; the
   others keep what they showed a frame, two or three before (material/planet_terrain_kept).

   A pixel's place is its ray's at the distance seen; its patch's values (vertex/terrain's `drawUser`) lie in the shadow
   frame's texture, a row a patch from its second on, and its place over the patch's grid (include/terrain_slope) follows from both (`gridAt`).

   Its surface (include/planet_surface) is the far body's, in the star's shadow map as well: the hills' and
   mountains' shadows on the ground, and the ships' and stations' (include/planet_sun_shadow). The ground's
   close detail reads its noise from the baked volume (`PLANET_GROUND_VOLUME`, include/planet_ground). Its rivers are
   found by the pixel (`PLANET_RIVERS`, include/planet_channels), and so is the ground's slope
   (`PLANET_TILE_SLOPE`, include/terrain_slope). Its ground bears the marks of what happens on it
   (`PLANET_GROUND_MARKS`, include/ground_marks), and it lies in the shade of its trees (`PLANET_TREES`,
   include/terrain_tree_shade).
----------------------------------------------------------------------------- */

#include fragment
#include planet_terrain_shade
