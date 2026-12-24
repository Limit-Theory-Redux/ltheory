/* -- A planet's terrain patch ---------------------------------------------------------
   Its surface (include/planet_surface) as the far body's, in the star's shadow map as well: the hills' and
   mountains' shadows on the ground, and the ships' and stations' (include/planet_sun_shadow). Its triangles
   are a few pixels across, so the depth its vertices give is the depth (`PLANET_VERTEX_DEPTH`). The ground's
   close detail reads its noise from the baked volume (`PLANET_GROUND_VOLUME`, include/planet_ground). Its rivers are
   found by the pixel (`PLANET_RIVERS`, include/planet_channels), and so is the ground's slope
   (`PLANET_TILE_SLOPE`, include/terrain_slope). Its ground bears the marks of what happens on it
   (`PLANET_GROUND_MARKS`, include/ground_marks), and it lies in the shade of its trees (`PLANET_TREES`,
   include/terrain_tree_shade).
----------------------------------------------------------------------------- */

#include fragment
#define PLANET_VERTEX_DEPTH
#define PLANET_GROUND_VOLUME
#include planet_sun_shadow
#group 3
uniform sampler3D groundVolume; // gen/ground_noise (include/planet_ground)
uniform sampler3D groundCells;  // gen/ground_cells (include/ground_marks)
uniform sampler2D drainage;     // its drainage cells (`PlanetChannelMap`, include/planet_channels)
#define PLANET_RIVERS
#define PLANET_ROCK_SHADE
#define PLANET_GROUND_MARKS
#include draw_block
#include terrain_rock_shade
#define PLANET_TREES
#include terrain_tree_shade
#define PLANET_TILE_SLOPE
#include terrain_slope
#include planet_surface
