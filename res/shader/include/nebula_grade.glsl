#ifndef include_nebula_grade
#define include_nebula_grade

#include color

/* --- Nebula grade ------------------------------------------------------------
    Brings any nebula to the same calm level, whatever its seed made: a flat
    haze sinks to black and leaves its structure, a dim one is lifted, a
    glaring one lowered, and the highlights ease into a cap that stays under
    the bloom. All in the nebula maps' gamma space.
----------------------------------------------------------------------------- */

// x: the mean luminance of `gas` over the sphere, y: its standard deviation.
// The includer declares `uniform samplerCube gas` first (naga takes no sampler
// as an argument)
vec2 nebulaStats(float lod) {
  const int kDirs = 128;
  float sum = 0.0, sum2 = 0.0;
  for (int i = 0; i < kDirs; ++i) {
    // Fibonacci sphere: an even spread of directions
    float y = 1.0 - (2.0 * float(i) + 1.0) / float(kDirs);
    float r = sqrt(max(0.0, 1.0 - y * y));
    float a = 2.39996323 * float(i);
    // Bounded, so one hot spot does not set the level of the whole sky
    float l = min(lum(textureLod(gas, vec3(r * cos(a), y, r * sin(a)), lod).xyz), 1.0);
    sum += l;
    sum2 += l * l;
  }
  float mean = sum / float(kDirs);
  return vec2(mean, sqrt(max(0.0, sum2 / float(kDirs) - mean * mean)));
}

// `target`: the mean luminance aimed for; `limit`: the brightest it may get
vec3 nebulaGrade(vec3 c, vec2 stats, float target, float limit) {
  float l = lum(c);
  if (l <= 1e-5) return vec3(0.0);
  // The veil: what is there in every direction. More of it goes the flatter
  // the sky is; it eases out, so no hard black edge shows
  float veil = 0.8 * max(0.0, stats.x - stats.y);
  float v = l * l / (l + veil);
  float mean = stats.x * stats.x / (stats.x + veil);
  v *= clamp(target / max(mean, 1e-3), 0.25, 2.0);
  // Eased into the limit from half of it
  float knee = 0.5 * limit;
  float room = limit - knee;
  if (v > knee) v = knee + room * (1.0 - exp(-(v - knee) / room));
  // Strong hues are drawn in, weak ones kept
  vec3 hue = c / l;
  float hi = max(hue.x, max(hue.y, hue.z)), lo = min(hue.x, min(hue.y, hue.z));
  float sat = (hi - lo) / max(hi, 1e-4);
  return max(vec3(0.0), v * mix(vec3(1.0), hue, 1.0 - 0.35 * sat));
}

#endif
