#include fragment
#include color

// Computes the mean luminance (x) and standard deviation (y) of `gas` over
// the sphere into a 1x1 target, so the nebula grading passes can sample it
// once instead of running the 128-sample loop per output texel.

#group 2
layout(std140) uniform Params {
    float lod;
};
#group 3
uniform samplerCube gas;

vec2 nebulaStats(float sampleLod) {
  const int kDirs = 128;
  float sum = 0.0, sum2 = 0.0;
  for (int i = 0; i < kDirs; ++i) {
    // Fibonacci sphere: an even spread of directions
    float y = 1.0 - (2.0 * float(i) + 1.0) / float(kDirs);
    float r = sqrt(max(0.0, 1.0 - y * y));
    float a = 2.39996323 * float(i);
    // Bounded, so one hot spot does not set the level of the whole sky
    float l = min(lum(textureLod(gas, vec3(r * cos(a), y, r * sin(a)), sampleLod).xyz), 1.0);
    sum += l;
    sum2 += l * l;
  }
  float mean = sum / float(kDirs);
  return vec2(mean, sqrt(max(0.0, sum2 / float(kDirs) - mean * mean)));
}

void main() {
  outColor = vec4(nebulaStats(lod), 0.0, 1.0);
}
