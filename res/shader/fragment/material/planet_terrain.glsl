/* -- A planet's terrain patch ---------------------------------------------------------
   Its surface (include/planet_surface) as the far body's, in the star's shadow map as well: the hills' and
   mountains' shadows on the ground, and the ships' and stations' (include/planet_sun_shadow). Its triangles
   are a few pixels across, so the depth its vertices give is the depth (`PLANET_VERTEX_DEPTH`).
----------------------------------------------------------------------------- */

#include fragment
#define PLANET_VERTEX_DEPTH
#include planet_sun_shadow
#include planet_surface
