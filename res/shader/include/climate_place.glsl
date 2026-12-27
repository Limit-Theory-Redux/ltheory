#ifndef include_climate_place
#define include_climate_place

#include planet_detail

// Where on its climate map the ground at `n` (unit) reads its climate: a fraction of a cell off, by noise, so the
// cells' straight edges never show in its snow lines and its deserts' edges. All that stands on the ground reads it
// there as well: a stone lies under the snow of the ground it stands on. Finer noise moves it by less, as much against
// its own size, so those edges run in and out at every scale, as a coast does, rather than in smooth curves.
vec3 climatePlace(vec3 n) {
  vec3 p = n * 20.0;
  vec3 at = n + 0.03 * vec3(gradNoise(p, 71u), gradNoise(p, 72u), gradNoise(p, 73u));
  float freq = 47.0;
  for (uint i = 0u; i < 3u; ++i) {
    vec3 q = n * freq + 5.3, cell = floor(q);
    at += 0.4 / freq * gradNoiseDAt(cell, q - cell, 75u + i).yzw;
    freq *= 2.4;
  }
  return normalize(at);
}

// What breaks up the edges of its climate at `n` (-1..1), its ground's variation `v` there (the map's, 0..1).
float climateJitter(vec3 n, float v) {
  return clamp(1.2 * (v - 0.5) + 0.7 * gradNoise(n * 80.0, 74u), -1.0, 1.0);
}

#endif
