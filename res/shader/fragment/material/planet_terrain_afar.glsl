/* -- A planet's terrain from high up ------------------------------------------------------
   material/planet_terrain for an eye so high over a planet that each of its pixels is wider than all that shows of the
   ground only from near by: its grains and stones, its trees one by one, its waves, the weather in the air under it.
   Left out as a program of its own, they cost nothing: neither their work nor the registers it would need.
----------------------------------------------------------------------------- */

#include fragment

#define PLANET_FROM_AFAR
#include planet_terrain_shade
