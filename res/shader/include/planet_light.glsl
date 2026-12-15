#ifndef include_planet_light
#define include_planet_light

/* -- The star's light on a planet ----------------------------------------------------------------------
   The nebulae's hue tints it (`nebulaLightTint`, include/space_fog) a little, more as the nebulae round the
   star's direction are brighter: the star's own colour leads (a nebula far behind the planet colours its
   sky's broad light, not the star's). Needs `fragment`, `gamma` and `space_fog` first.
----------------------------------------------------------------------------- */

// The nebulae's brightness (luminance of the environment's broad light) at which they tint the most, and that
// most: the share of the way from the star's colour to theirs.
const float kPlanetNebulaTintFull = 0.5;
const float kPlanetNebulaTintMost = 0.2;

vec3 planetNebulaTint(vec3 toStar) {
  vec3 neb = linear(textureLod(irMap, toStar, 8.0).xyz) + linear(textureLod(irMap, -toStar, 8.0).xyz);
  float lum = dot(neb, vec3(0.2126, 0.7152, 0.0722));
  return nebulaLightTint(toStar, spaceLightTint * kPlanetNebulaTintMost
                                  * smoothstep(0.0, kPlanetNebulaTintFull, lum));
}

#endif
