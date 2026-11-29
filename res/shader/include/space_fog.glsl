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

const float spaceFogDensity = 3.5e-4;  // per world unit: 10 % at 300, 50 % at 2000, 97 % at 10000
const float spaceFogMax     = 0.95;
const float spaceHazeLod    = 5.0;     // the nebula map's mip the haze takes its colour from
const float spaceLightTint  = 1.0;     // how far the star's light takes the nebula's hue
const float spaceSkyHaze    = 0.6;     // how much haze lies over the backdrop (softens its wisps, fills its black)

// The haze: half the backdrop behind it, softened, and half the nebula's light
// from all round (the irradiance map), which the medium scatters too: the gaps
// between the nebula's bright wisps fill with its glow instead of going black.
const float spaceHazeSaturation = 2.2; // the haze is the nebula's colour, deepened

vec3 spaceBackdropHaze(vec3 V) {
  vec3 h = 0.5 * linear(textureLod(envMap, V, spaceHazeLod).xyz) + 0.5 * linear(texture(irMap, V).xyz);
  float lum = dot(h, vec3(0.2126, 0.7152, 0.0722));
  return max(mix(vec3(lum), h, spaceHazeSaturation), vec3(0.0));
}

// The colour the star's light takes in the nebula (as in the original game,
// where the whole scene is cast in the nebula's hue): the hue of the nebula's
// overall light (the irradiance map's lowest mip round the star), mixed
// `strength` of the way from white, at the same luminance.
vec3 nebulaLightTint(vec3 toStar, float strength) {
  vec3 neb = linear(textureLod(irMap, toStar, 8.0).xyz) + linear(textureLod(irMap, -toStar, 8.0).xyz);
  float lum = dot(neb, vec3(0.2126, 0.7152, 0.0722));
  vec3 hue = lum > 1e-6 ? min(neb / lum, vec3(4.0)) : vec3(1.0);
  return mix(vec3(1.0), hue, strength);
}

float spaceFogAmount(float dist) {
  return min(1.0 - exp(-spaceFogDensity * dist), spaceFogMax);
}

vec3 spaceFog(vec3 color, vec3 V, float dist) {
  return mix(color, spaceBackdropHaze(V), spaceFogAmount(dist));
}

#endif
