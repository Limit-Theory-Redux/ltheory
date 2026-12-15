#ifndef include_planet_light
#define include_planet_light

/* -- The star's light on a planet ----------------------------------------------------------------------
   The nebulae's hue tints it (`nebulaLightTint`, include/space_fog) as much as the nebulae round the star's
   direction are bright: under faint nebulae the light keeps its own colour, under bright ones it takes
   theirs. Needs `fragment`, `gamma` and `space_fog` first.
----------------------------------------------------------------------------- */

// The nebulae's brightness (luminance of the environment's broad light) at which they tint fully.
const float kPlanetNebulaTintFull = 0.12;

vec3 planetNebulaTint(vec3 toStar) {
  vec3 neb = linear(textureLod(irMap, toStar, 8.0).xyz) + linear(textureLod(irMap, -toStar, 8.0).xyz);
  float lum = dot(neb, vec3(0.2126, 0.7152, 0.0722));
  return nebulaLightTint(toStar, spaceLightTint * saturate(lum / kPlanetNebulaTintFull));
}

#endif
