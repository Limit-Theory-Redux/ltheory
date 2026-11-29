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

   Usage: #include space_fog (needs `envMap` and `irMap`: fragment).
     spaceFogDensity            extinction of the medium per world unit
     spaceBackdropHaze(V)       the haze colour looking along V (eye to point)
     spaceFog(color, V, dist)   something `dist` world units away, fogged
----------------------------------------------------------------------------- */

#include gamma

const float spaceFogDensity = 2.5e-4;  // per world unit: 7 % at 300, 40 % at 2000, 92 % at 10000
const float spaceFogMax     = 0.95;
const float spaceHazeLod    = 5.0;     // the nebula map's mip the haze takes its colour from

// The haze: half the backdrop behind it, softened, and half the nebula's light
// from all round (the irradiance map), which the medium scatters too: the gaps
// between the nebula's bright wisps fill with its glow instead of going black.
vec3 spaceBackdropHaze(vec3 V) {
  return 0.5 * linear(textureLod(envMap, V, spaceHazeLod).xyz) + 0.5 * linear(texture(irMap, V).xyz);
}

float spaceFogAmount(float dist) {
  return min(1.0 - exp(-spaceFogDensity * dist), spaceFogMax);
}

vec3 spaceFog(vec3 color, vec3 V, float dist) {
  return mix(color, spaceBackdropHaze(V), spaceFogAmount(dist));
}

#endif
