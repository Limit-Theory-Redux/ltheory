#ifndef include_air_burn
#define include_air_burn

#include thermal_glow

/* -- Air struck at speed ------------------------------------------------------------
   The light of a planet's air where a ship flies into it far faster than sound: squeezed
   before the ship it heats up and glows, from a dull red over orange to white, and torn into
   ions at the highest heat it turns blue-white and violet. Behind the ship it thins
   and cools: where it was ions through pink and magenta (nitrogen's and oxygen's own light), then orange to red.

   Usage: #include air_burn
     airGlow(kelvin)   the light of the struck air at that temperature
     airWake(kelvin)   the light of the air streaming off behind
     airShown(kelvin)  0..1, how much of it there is to see: none below a faint red
----------------------------------------------------------------------------------- */

vec3 airGlow(float kelvin) {
  float ions = smoothstep(4500.0, 9000.0, kelvin);
  return mix(thermalGlow(min(kelvin, 6000.0)), vec3(1.15, 1.35, 2.9), 0.85 * ions);
}

vec3 airWake(float kelvin) {
  vec3 c = airGlow(kelvin);
  float light = dot(c, vec3(0.2126, 0.7152, 0.0722));
  return mix(c, light * vec3(1.9, 0.62, 1.25), 0.4 * smoothstep(2800.0, 6000.0, kelvin));
}

float airShown(float kelvin) {
  return smoothstep(2100.0, 3600.0, kelvin);
}

#endif
