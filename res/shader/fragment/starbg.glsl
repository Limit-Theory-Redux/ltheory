#include fragment
#include deferred
#include gamma
#include color
#include math

// Group 2: set with `pass:alloc` before drawing the stars.
#group 2
layout(std140) uniform StarBackgroundParams {
  float brightnessScale;
};

// A star's own slow flicker, about 1: its rate and moment from its colour,
// which no two stars share. Whole turns an hour, where shaderTime wraps
float twinkle(vec3 c) {
  vec3 h = fract(sin(dot(c, vec3(9173.1, 5417.7, 7331.3))) * vec3(4137.3, 8371.4, 1890.6));
  float t = shaderTime * (2.0 * PI / 3600.0);
  float a = sin(floor(mix(500.0, 1300.0, h.x)) * t + 6.28 * h.y);
  float b = sin(floor(mix(1500.0, 2900.0, h.y)) * t + 6.28 * h.z);
  return 1.0 + mix(0.08, 0.35, h.z * h.z) * (0.65 * a + 0.35 * b);
}

void main() {
  float r = length(uv);
  float a = 0.0;
  // float fog = getFoginess(farPlane);
  float fog = 0.0;
  vec4 bg = min(linear(texture(envMap, vertPos)), vec4(1.0));  // not the star's own core
  vec3 c = vertNormal;
  c *= mix(vec3(1.0), bg.xyz, 0.5);
  a += 0.5 * exp(-9.0 * sqrt(r));
  a += 1.0 * exp(-pow2(30.0 * r));
  c *= a*a;
  c *= brightnessScale * twinkle(vertNormal);

  setAlbedo(c.xyz);
  setAlpha(1.0);
}
