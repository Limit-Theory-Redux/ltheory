#ifndef include_gradient_noise
#define include_gradient_noise

/* -- Gradient noise --------------------------------------------------------------
   3D gradient noise on an integer lattice, smooth in its slope and its curve: its
   zero crossings are clean surfaces, and where two fields cross zero together a clean
   curve, at any distance. Eight hashes and dot products a call, so for baking rather
   than for a march.

   Usage: #include gradient_noise
     gradientNoise3(p)    about -1..1, mean 0, one cell per unit
     gradientNoise3v(p)   three independent ones
----------------------------------------------------------------------------- */

vec3 gradientAt(ivec3 c) {
  uint h = (uint(c.x) * 73856093u) ^ (uint(c.y) * 19349663u) ^ (uint(c.z) * 83492791u);
  h ^= h >> 16u;
  h *= 0x7feb352du;
  h ^= h >> 15u;
  h *= 0x846ca68bu;
  h ^= h >> 16u;
  // Two halves of the hash: a point on the sphere
  float z = float(h & 0xffffu) * (2.0 / 65535.0) - 1.0;
  float a = float(h >> 16u) * (6.2831853 / 65536.0);
  float r = sqrt(max(1.0 - z * z, 0.0));
  return vec3(r * cos(a), r * sin(a), z);
}

float gradientNoise3(vec3 p) {
  vec3 fl = floor(p);
  vec3 f = p - fl;
  ivec3 c = ivec3(fl);
  vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  float a = mix(dot(gradientAt(c), f), dot(gradientAt(c + ivec3(1, 0, 0)), f - vec3(1.0, 0.0, 0.0)), u.x);
  float b = mix(dot(gradientAt(c + ivec3(0, 1, 0)), f - vec3(0.0, 1.0, 0.0)),
                dot(gradientAt(c + ivec3(1, 1, 0)), f - vec3(1.0, 1.0, 0.0)), u.x);
  float d = mix(dot(gradientAt(c + ivec3(0, 0, 1)), f - vec3(0.0, 0.0, 1.0)),
                dot(gradientAt(c + ivec3(1, 0, 1)), f - vec3(1.0, 0.0, 1.0)), u.x);
  float e = mix(dot(gradientAt(c + ivec3(0, 1, 1)), f - vec3(0.0, 1.0, 1.0)),
                dot(gradientAt(c + ivec3(1, 1, 1)), f - vec3(1.0, 1.0, 1.0)), u.x);
  return 1.6 * mix(mix(a, b, u.y), mix(d, e, u.y), u.z);
}

vec3 gradientNoise3v(vec3 p) {
  return vec3(gradientNoise3(p), gradientNoise3(p + vec3(17.3, 4.1, 9.7)), gradientNoise3(p + vec3(-8.2, 21.9, 3.3)));
}

#endif
