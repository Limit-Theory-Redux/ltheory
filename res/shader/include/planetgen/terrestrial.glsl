#ifndef include_planetgen_terrestrial
#define include_planetgen_terrestrial

/* -- Planet generator: land and sea --------------------------------------------
   Continents from a domain-warped fbm, eroded mountain ranges on the land,
   moisture and latitude biomes. `p` is the seeded noise position (the unit
   direction plus the seed's offset), `lat` the sine of the latitude.

   Usage: #include planetgen/noise, then #include planetgen/terrestrial
----------------------------------------------------------------------------- */

// The continent field: the sea where it is below 0. `scale` sizes the land
// masses (1 Earth-like, more smaller ones), `sea` raises the sea.
float pgContinents(vec3 p, float scale, float sea) {
  vec3 w = pgWarp(p * 1.1 * scale, 4);
  return pgFbm(p * 1.25 * scale + w * 0.9, 9) - sea;
}

// How mountainous the land is here, [0, 1]: ranges inland, not at the coast
float pgMountains(vec3 p, float scale, float cont) {
  float land = smoothstep(-0.02, 0.12, cont);
  return pgRidge(p * 3.5 * scale + vec3(3.1), 9) * land
       * smoothstep(0.05, 0.35, cont + pgFbm(p * 2.0, 3) * 0.25);
}

// The height, about [-0.6, 1] (0 the shore), the continent field, and the
// mountain factor (0 on deep sea)
float pgTerrain(vec3 p, float scale, float sea, float mountains, out float cont, out float mtn) {
  cont = pgContinents(p, scale, sea);
  float land = smoothstep(-0.02, 0.12, cont);
  if (land <= 0.0) {
    mtn = 0.0;
    return cont * 0.6;
  }
  mtn = pgMountains(p, scale, cont);
  return cont * 0.6 + mtn * 0.55 * mountains
       + pgFbm(p * 24.0, 6) * 0.03 * land;
}

// How wet the land is, [0, 1]: noise, wet tropics, dry horse latitudes,
// `bias` wetter (+) or drier (-) everywhere. The belts wander and break up,
// so no desert ends along a line of latitude
float pgMoisture(vec3 p, float lat, float bias) {
  float m = pgFbm(p * 3.0 + 13.0, 5) * 0.5 + 0.5 + bias + pgFbm(p * 11.0 + 4.0, 7) * 0.35;
  lat = abs(lat + pgFbm(p * 2.3 + 31.0, 6) * 0.55);
  m += 0.35 * exp(-pow(lat / 0.18, 2.0)) - 0.30 * exp(-pow((lat - 0.35) / 0.10, 2.0));
  return clamp(m, 0.0, 1.0);
}

// The polar ice, [0, 1]: from `cap` (sine of the latitude) poleward, ragged
float pgIceCap(vec3 p, float lat, float cap) {
  return smoothstep(cap, cap + 0.04, lat + pgFbm(p * 7.0, 4) * 0.05);
}

#endif
