/* -- A planet's or moon's far body -------------------------------------------------
   Its surface (include/planet_surface), in the star's light unshadowed by anything but itself.
----------------------------------------------------------------------------- */

#include fragment

float planetSunShadow(vec3 p, vec3 N, vec3 L) {
  return 1.0;
}

#include planet_surface
