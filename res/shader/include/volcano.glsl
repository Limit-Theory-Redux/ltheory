#ifndef include_volcano
#define include_volcano

/* -- Volcanoes ------------------------------------------------------------------
   The active volcanoes of a world with molten lava: their places, sizes and wind,
   drawn from the world's seed alone, so its baked surface (gen/planet: the cones,
   calderas and flows) and its material (material/planet: the ash plumes and the
   vents' glow) agree on where each stands. `volcanoes` (0..1) is the share of
   kVolcanoes that are active. Requires: noise.
------------------------------------------------------------------------------- */

const int kVolcanoes = 8;

// How many of a world's volcanoes are active.
int volcanoCount(float volcanoes) {
  return int(floor(clamp(volcanoes, 0.0, 1.0) * float(kVolcanoes) + 0.5));
}

// The i-th volcano: xyz its summit's direction (unit), w its cone's radius (radians over the surface).
vec4 volcanoAt(int i, float seed) {
  vec3 r = noise3(seed * 53.17 + float(i) * 11.31 + 0.7);
  vec3 c = normalize(r * 2.0 - 1.0 + vec3(1e-3, 2e-3, 3e-3));
  // Mostly at low latitudes, where a world's tides heat its crust most.
  c = normalize(vec3(c.x, c.y * 0.6, c.z));
  float size = 0.05 + 0.07 * noise(vec4(c, seed + 1.3));
  return vec4(c, size);
}

// A frame on the surface at `c`: x east, y north (a pole's east is any direction).
mat2x3 volcanoFrame(vec3 c) {
  vec3 east = normalize(cross(abs(c.y) > 0.99 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0), c));
  return mat2x3(east, cross(c, east));
}

// The way the wind blows over `c` (radians from east, toward north): the prevailing wind, east or west, a little
// turned.
float volcanoWind(vec3 c, float seed) {
  return (noise(vec4(c, seed + 5.0)) > 0.5 ? 0.0 : PI) + 0.6 * (noise(vec4(c, seed + 6.0)) - 0.5);
}

// `p` (a unit direction) in the volcano's frame: the distance east and north of its summit (radians).
vec2 volcanoLocal(vec3 p, vec3 c) {
  mat2x3 f = volcanoFrame(c);
  vec3 dp = p - c * dot(p, c);
  return vec2(dot(dp, f[0]), dot(dp, f[1]));
}

// As `volcanoLocal` for the direction `hi + lo`: near the summit `hi - c` is exact, so the place holds far
// finer than a float on the sphere does.
vec2 volcanoLocal(vec3 hi, vec3 lo, vec3 c) {
  mat2x3 f = volcanoFrame(c);
  vec3 v = (hi - c) + lo;
  vec3 dp = v - c * dot(v, c);
  return vec2(dot(dp, f[0]), dot(dp, f[1]));
}

#endif
