#ifndef include_space_fog
#define include_space_fog

/* -- Space fog ------------------------------------------------------------------
   The haze of the original Limit Theory: space is filled with a soft haze in the
   nebula's colours, glowing warm toward the sun; the backdrop is seen through
   some of it, and the further away something is, the more it sinks into the
   haze, until far planets are little more than their lit rims and near things
   stand out as silhouettes against it.

   - hazeColor(V): the haze looking along V: the hue of the nebula there (the
     blurred irradiance map) at no less than a floor brightness, so a dark
     nebula still gives a coloured haze, plus the sun-lit glow.
   - the backdrop (skybox) gets `spaceSkyHaze` of it.
   - things fade into the haze itself with distance, never toward the sharp
     backdrop (that would show the nebula through a fogged planet).

   Used by the deferred composite (the backdrop and everything opaque) and by
   materials drawn after it that should sit in the same haze (planetary rings,
   atmospheres, the star field).

   Usage: #include space_fog (needs `irMap` and `starDir`: fragment,
   view_block). V is the unit direction from the eye, camera-relative world.
     spaceFog(color, V, dist)  something `dist` world units away
     spaceSky(color, V)        the backdrop
----------------------------------------------------------------------------- */

#include gamma

const float spaceFogDistance = 8000.0;   // e-folding distance of the fade into the haze
const float spaceFogMax      = 0.6; 
const float spaceSkyHaze     = 0.0;      // how much haze lies over the backdrop
const float spaceHazeFloor   = 0.06;     // the haze's least brightness (linear)
const vec3  spaceGlowColor   = vec3(1.0, 0.8, 0.55);

float spaceSunAlign(vec3 V) {
  return max(dot(V, normalize(starDir)), 0.0);
}

vec3 hazeColor(vec3 V) {
  // Only the nebula's broadest light (the lowest mips: a region's average),
  // so no structure of the backdrop can show in the haze over a planet.
  vec3 nebula = linear(mix(textureLod(irMap, V, 8.0).xyz, textureLod(irMap, V, 6.0).xyz, 0.5));
  float lum = dot(nebula, vec3(0.2126, 0.7152, 0.0722));
  // The nebula's hue, a little desaturated so a faint, noisy nebula cannot give
  // a garish one.
  vec3 hue = lum > 1e-5 ? min(nebula / lum, vec3(3.0)) : vec3(1.0);
  hue = mix(vec3(1.0), hue, 0.75);
  // Where the nebula is bright the haze is brighter (the nebula is the haze),
  // from its blurred light only, never its sharp wisps: the haze lies in front
  // of what it fogs, so a fogged planet must not show the backdrop's detail.
  vec3 haze = hue * max(3.0 * lum, spaceHazeFloor);
  // Dust lit by the sun: a wide glow over half the sky, brightest toward it.
  float c = spaceSunAlign(V);
  haze += spaceGlowColor * (0.02 + 0.6 * pow(c, 3.0) + 0.8 * pow(c, 16.0));
  return haze;
}

float spaceFogAmount(float dist) {
  return spaceFogMax * (1.0 - exp(-dist / spaceFogDistance));
}

vec3 spaceFog(vec3 color, vec3 V, float dist) {
  return mix(color, hazeColor(V), spaceFogAmount(dist));
}

vec3 spaceSky(vec3 color, vec3 V) {
  return mix(color, hazeColor(V), spaceSkyHaze);
}

#endif
