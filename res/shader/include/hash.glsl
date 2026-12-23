#ifndef include_hash
#define include_hash

/* -- Shared integer PCG and screen-space IGN hashes ---------------------------
   Bit-exact integer PCG hashes (Jarzynski & Olano, JCGT 2020) for cross-GPU
   determinism across Metal, Vulkan, and DX12, plus Interleaved Gradient Noise
   for screen-space dithering and grain without supersampled sine striping.

   Float inputs canonicalize -0.0 with `x + 0.0` before `floatBitsToUint`, and
   unsigned outputs are scaled with `(h >> 8u) * (1.0 / 16777216.0)` so results
   are exact 24-bit floats strictly in [0.0, 1.0).
----------------------------------------------------------------------------- */

uint pcgHash(uint v) {
  uint state = v * 747796405u + 2891336453u;
  uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
  return (word >> 22u) ^ word;
}

uvec2 pcgHash2(uvec2 v) {
  v = v * 1664525u + 1013904223u;
  v.x += v.y * 1664525u;
  v.y += v.x * 1664525u;
  v ^= v >> 16u;
  v.x += v.y * 1664525u;
  v.y += v.x * 1664525u;
  v ^= v >> 16u;
  return v;
}

uvec3 pcgHash3(uvec3 v) {
  v = v * 1664525u + 1013904223u;
  v.x += v.y * v.z;
  v.y += v.z * v.x;
  v.z += v.x * v.y;
  v ^= v >> 16u;
  v.x += v.y * v.z;
  v.y += v.z * v.x;
  v.z += v.x * v.y;
  return v;
}

uvec4 pcgHash4(uvec4 v) {
  v = v * 1664525u + 1013904223u;
  v.x += v.y * v.w;
  v.y += v.z * v.x;
  v.z += v.x * v.y;
  v.w += v.y * v.z;
  v ^= v >> 16u;
  v.x += v.y * v.w;
  v.y += v.z * v.x;
  v.z += v.x * v.y;
  v.w += v.y * v.z;
  return v;
}

float pcgToFloat(uint h) {
  return float(h >> 8u) * (1.0 / 16777216.0);
}

vec2 pcgToFloat(uvec2 h) {
  return vec2(h >> 8u) * (1.0 / 16777216.0);
}

vec3 pcgToFloat(uvec3 h) {
  return vec3(h >> 8u) * (1.0 / 16777216.0);
}

vec4 pcgToFloat(uvec4 h) {
  return vec4(h >> 8u) * (1.0 / 16777216.0);
}

float pcgHash11(float x) {
  return pcgToFloat(pcgHash(floatBitsToUint(x + 0.0)));
}

float pcgHash12(vec2 x) {
  return pcgToFloat(pcgHash2(floatBitsToUint(x + vec2(0.0))).x);
}

float pcgHash13(vec3 x) {
  return pcgToFloat(pcgHash3(floatBitsToUint(x + vec3(0.0))).x);
}

float pcgHash14(vec4 x) {
  return pcgToFloat(pcgHash4(floatBitsToUint(x + vec4(0.0))).x);
}

vec2 pcgHash21(float x) {
  uint b = floatBitsToUint(x + 0.0);
  return pcgToFloat(pcgHash2(uvec2(b, b ^ 0x9e3779b9u)));
}

vec3 pcgHash31(float x) {
  uint b = floatBitsToUint(x + 0.0);
  return pcgToFloat(pcgHash3(uvec3(b, b ^ 0x9e3779b9u, b ^ 0x85ebca6bu)));
}

vec4 pcgHash41(float x) {
  uint b = floatBitsToUint(x + 0.0);
  return pcgToFloat(pcgHash4(uvec4(b, b ^ 0x9e3779b9u, b ^ 0x85ebca6bu, b ^ 0xc2b2ae35u)));
}

vec3 pcgHash33(vec3 x) {
  return pcgToFloat(pcgHash3(floatBitsToUint(x + vec3(0.0))));
}

// Interleaved Gradient Noise (Jorge Jimenez) for screen-space gl_FragCoord.xy.
float interleavedGradientNoise(vec2 fragCoord) {
  return fract(52.9829189 * fract(dot(fragCoord, vec2(0.06711056, 0.00583715))));
}

#endif
