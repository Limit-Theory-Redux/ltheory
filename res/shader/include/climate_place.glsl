#ifndef include_climate_place
#define include_climate_place

#include planet_detail

// Where on its climate map the ground at `n` (unit) reads its climate: a fraction of a cell off, by noise, so the
// cells' straight edges never show in its snow lines and its deserts' edges. All that stands on the ground reads it
// there as well: a stone lies under the snow of the ground it stands on.
vec3 climatePlace(vec3 n) {
  vec3 p = n * 20.0;
  return normalize(n + 0.03 * vec3(gradNoise(p, 71u), gradNoise(p, 72u), gradNoise(p, 73u)));
}

// What breaks up the edges of its climate at `n` (-1..1), its ground's variation `v` there (the map's, 0..1).
float climateJitter(vec3 n, float v) {
  return clamp(1.2 * (v - 0.5) + 0.7 * gradNoise(n * 80.0, 74u), -1.0, 1.0);
}

#endif
