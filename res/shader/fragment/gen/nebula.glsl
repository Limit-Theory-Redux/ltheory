/* --- Here Lies Magic <3 --------------------------------------------------- */

#include fragment
#include color
#include math
#include noise

#define ENABLE_HORIZON 0

#group 2
layout(std140) uniform Params {
    vec4 genLook;   // face data written by TexGen.Cube (must stay the first three members)
    vec4 genUp;
    vec4 genSize;   // x = face size in pixels
    vec3 color;
    float roughness;
    float seed;
    float graded;         // 0: the raw gas alone (the probe), 1: graded, with the star
    vec3 genStarDir;
    float meanBrightness; // see nebula_grade
    float maxBrightness;
};
#group 3
uniform sampler1D lutR;
uniform sampler1D lutG;
uniform sampler1D lutB;
uniform sampler2D statsTex; // precomputed 1x1 (mean, stddev) from gen/nebula_stats

#include texcube
#include nebula_grade

const float kScale      = 0.040;
const float kSamples    = 128.00;
const int kIterations   = 30;

const float kBrightConstant = 0.060;
const float kBrightCell     = 0.004;

/* Thanks Kali! :) Kaliset 4D extension with noise injection & warping. */
float magic(vec3 p) {
  vec4 z = vec4(vec3(0.53) + p, 0.0);
  float a = 0.0, l = 0.0, tw = 0.0, w = 1.0;
  vec4 c = vec4(0.5, 0.55, 0.45, 0.6);
  for (int i = 0; i < kIterations; ++i) {
    float m = dot(z, z);
    z = abs(z) / m - c;
    z += 0.02 * log(1.e-10 + noise4(float(i) + seed));
    z += 0.25 * sin(z);
    a += w * exp(-2.0 * pow2(l - m));
    tw += w;
    if (i > 3) w *= roughness;
    l = m;
    c = c.yzwx;
  }
  return 0.5 + 0.5 * min(cos(30.0 * a / tw), sin(40.0 * a / tw));
}

float bgDensity(vec3 p) {
  return kBrightConstant + kBrightCell * fSmoothNoise(p * 4.0 + seed, 8, 2.0);
}

vec4 generate(vec3 dir) {
  float stretch = 1.0 + exp(-8.0 * abs(dir.y));
  vec3 bg = vec3(bgDensity(dir));
  #if ENABLE_HORIZON
    bg *= stretch;
  #endif
  float opacity = 1.0;
  float w = 1.0 / float(kSamples);

  /* Central Star. */
  vec3 star; {
    /* Dots between normalized Vec3fs may still be > 1 due to fp precision! */
    float d = max(0.0, 1.0 - dot(dir, genStarDir));
    // A tight core and a faint halo: it reads as a star without washing out
    // the sky about it. Pale, whatever the gas's colour
    float dd = 4.0 * exp(-sqrt(4096.0 * d)) + 0.45 * exp(-sqrt(sqrt(1024.0 * d)));
    vec3 tint = color / max(1e-3, max(color.x, max(color.y, color.z)));
    star = dd * mix(vec3(1.0), tint, 0.5);
  }

  /* Absorption: what the gas does to the light behind it along this ray. Near
     its bright filaments it emits, so it can multiply the light many times. */
  vec3 through = vec3(1.0);
  {
    vec3 cEmit = color;
    dir *= kScale;
    #if ENABLE_HORIZON
      dir *= stretch;
    #endif
    for (float i = 0.0; i < kSamples; ++i) {
      vec3 p = dir * i * w;
      float t = magic(p);
      t = exp(-t * t);
      vec3 wave = vec3(
        texture(lutR, t).x,
        texture(lutG, t).x,
        texture(lutB, t).x);
      wave *= sqrt(wave);

      const float k = 6.0;
      const float q = 1.2;
      vec3 vs = exp(-q * wave * t);
      vs -= 1.25 *         exp(-pow( 8.0 * abs(t - 0.90), 0.75));
      vs += 0.50 * cEmit * exp(-pow(10.0 * abs(t - 0.90), 0.50));
      through *= exp(-k * w * vs);
      opacity *= exp(-k * w * avg(vs));
    }
  }

  vec3 c = min(bg * through, vec3(64.0));
  if (graded > 0.5) {
    /* The star's glow is dimmed by the gas in front of it, never brightened. */
    c = nebulaGrade(c, texture(statsTex, vec2(0.5)).xy, meanBrightness, maxBrightness);
    c += star * min(through, vec3(1.0));
  }
  return vec4(c, opacity);
}

void main() {
  vec3 dir = cubeMapDir(uv);
  outColor = generate(dir);
}
