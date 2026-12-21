/* -- A planet's terrain patch ---------------------------------------------------------
   Its surface (include/planet_surface) as the far body's, in the star's shadow map as well: the hills' and
   mountains' shadows on the ground, and the ships' and stations' (include/planet_sun_shadow). Its triangles
   are a few pixels across, so the depth its vertices give is the depth (`PLANET_VERTEX_DEPTH`). The ground's
   close detail reads its noise from the baked volume (`PLANET_GROUND_VOLUME`, include/planet_ground).
----------------------------------------------------------------------------- */

#include fragment
#define PLANET_VERTEX_DEPTH
#define PLANET_GROUND_VOLUME
#include planet_sun_shadow
#group 3
uniform sampler3D groundVolume; // gen/ground_noise (include/planet_ground)
#define PLANET_ROCK_SHADE
#include draw_block
#include terrain_rock_shade
#include planet_surface
