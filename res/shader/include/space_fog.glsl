#ifndef include_space_fog
#define include_space_fog

/* -- Space fog ------------------------------------------------------------------
   The haze of the original Limit Theory: what is far away sinks into the nebula
   behind it. A thing seen through the haze fades toward the backdrop in its
   direction, softened (a blurred mip of the nebula map): where the nebula is
   dark the haze is dark, where it glows the haze glows, and the backdrop itself
   stays sharp and untouched. Near things stay crisp; at a planet's distance the
   haze takes a good part of it.

   The opaque scene goes through the raymarched version (light/volfog.glsl: the
   medium varies with nebula wisps in world space, and the sun's glow in it is
   shadowed by planets); what is drawn after the composite (planetary rings,
   atmospheres) uses the analytic one here, with the same medium.

   Usage: #include space_fog (needs `envMap`: fragment).
     spaceFogDensity            extinction of the medium per world unit
     spaceBackdropHaze(V)       the haze colour looking along V (eye to point)
     spaceFog(color, V, dist)   something `dist` world units away, fogged
----------------------------------------------------------------------------- */

#include gamma

const float spaceFogDensity = 1.5e-4;  // per world unit: 4 % at 300, 36 % at 3000, 78 % at 10000
const float spaceFogMax     = 0.95;
const float spaceHazeLod    = 5.0;     // the nebula map's mip the haze takes its colour from

vec3 spaceBackdropHaze(vec3 V) {
  return linear(textureLod(envMap, V, spaceHazeLod).xyz);
}

float spaceFogAmount(float dist) {
  return min(1.0 - exp(-spaceFogDensity * dist), spaceFogMax);
}

vec3 spaceFog(vec3 color, vec3 V, float dist) {
  return mix(color, spaceBackdropHaze(V), spaceFogAmount(dist));
}

#endif
