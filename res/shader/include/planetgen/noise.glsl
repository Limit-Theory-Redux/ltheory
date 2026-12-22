#ifndef include_planetgen_noise
#define include_planetgen_noise

/* -- Planet generator noise ---------------------------------------------------
   Gradient noise on an integer hash (pcg3d), so a seed makes the same planet
   on every GPU and compiler (no `fract(sin(x))`). The building blocks of the
   planet bake (gen/planetbake): fbm, eroded ridges, domain warp.

   Usage: #include planetgen/noise
----------------------------------------------------------------------------- */

uvec3 pgPcg(uvec3 v) {
  v = v * 1664525u + 1013904223u;
  v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
  v ^= v >> 16u;
  v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
  return v;
}

vec3 pgGrad(vec3 i) {
  uvec3 h = pgPcg(uvec3(ivec3(i) + ivec3(4096)));
  return normalize(vec3(h & 0xffffu) / 32767.5 - 1.0);
}

// A hash of a lattice point in [0, 1]
float pgHash(vec3 i) {
  return float(pgPcg(uvec3(ivec3(i) + ivec3(4096))).x & 0xffffffu) / 16777215.0;
}

// Gradient noise with a quintic fade, about [-0.9, 0.9]
float pgNoise(vec3 p) {
  vec3 i = floor(p), f = fract(p);
  vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  float a = dot(pgGrad(i), f);
  float b = dot(pgGrad(i + vec3(1, 0, 0)), f - vec3(1, 0, 0));
  float c = dot(pgGrad(i + vec3(0, 1, 0)), f - vec3(0, 1, 0));
  float d = dot(pgGrad(i + vec3(1, 1, 0)), f - vec3(1, 1, 0));
  float e = dot(pgGrad(i + vec3(0, 0, 1)), f - vec3(0, 0, 1));
  float g = dot(pgGrad(i + vec3(1, 0, 1)), f - vec3(1, 0, 1));
  float h = dot(pgGrad(i + vec3(0, 1, 1)), f - vec3(0, 1, 1));
  float k = dot(pgGrad(i + vec3(1, 1, 1)), f - vec3(1, 1, 1));
  return mix(mix(mix(a, b, u.x), mix(c, d, u.x), u.y),
             mix(mix(e, g, u.x), mix(h, k, u.x), u.y), u.z);
}

// Each octave turned, so the lattice does not line up between them
const mat3 kPgTurn = mat3(0.00, 0.80, 0.60, -0.80, 0.36, -0.48, -0.60, -0.48, 0.64);

// Fractal sum of `octaves` octaves, about [-1, 1]
float pgFbm(vec3 p, int octaves) {
  float a = 0.5, s = 0.0;
  for (int i = 0; i < 12; i++) {
    if (i >= octaves) break;
    s += a * pgNoise(p);
    p = kPgTurn * p * 2.02;
    a *= 0.5;
  }
  return s;
}

// Eroded ridges, [0, 1]: each octave's weight follows the ones before, so
// the crests are sharp and the valleys between them smooth
float pgRidge(vec3 p, int octaves) {
  float a = 0.5, s = 0.0, w = 1.0;
  for (int i = 0; i < 12; i++) {
    if (i >= octaves) break;
    float n = 1.0 - abs(pgNoise(p) * 1.6);
    n *= n;
    s += n * a * w;
    w = clamp(n * 1.4, 0.0, 1.0);
    p = kPgTurn * p * 2.03;
    a *= 0.5;
  }
  return s;
}

// A domain warp: three fbm fields, about [-1, 1] each
vec3 pgWarp(vec3 p, int octaves) {
  return vec3(pgFbm(p, octaves), pgFbm(p + vec3(5.3, 1.7, 0.0), octaves),
              pgFbm(p + vec3(9.1, 0.0, 3.3), octaves));
}

// `p` turned about the unit axis `c` by an angle that peaks a little off
// the centre and dies out by about `r` radians: a storm's spiral
vec3 pgSwirl(vec3 p, vec3 c, float k, float r) {
  float d = acos(clamp(dot(p, c), -1.0, 1.0));
  float a = k * exp(-d * d / (r * r)) * (1.0 - exp(-d * d / (r * r * 0.02)));
  float ca = cos(a), sa = sin(a);
  return p * ca + cross(c, p) * sa + c * dot(c, p) * (1.0 - ca);
}

#endif
