#include fragment
#include deferred
#include gamma
#include color
#include math
#include space_fog

// Group 2: set with `pass:alloc` before drawing the stars.
#group 2
layout(std140) uniform StarBackgroundParams {
  float brightnessScale;
};

void main() {
  float r = length(uv);
  float a = 0.0;
  // float fog = getFoginess(farPlane);
  float fog = 0.0;
  vec4 bg = linear(texture(envMap, vertPos));
  vec3 c = vertNormal;
  c *= mix(vec3(1.0), bg.xyz, 0.5);
  a += 0.5 * exp(-9.0 * sqrt(r));
  a += 1.0 * exp(-pow2(30.0 * r));
  c *= a*a;
  c *= brightnessScale;
  // Seen through the haze over the backdrop (drawn after the composite).
  c *= 1.0 - 0.9 * spaceSkyHaze;

  setAlbedo(c.xyz);
  setAlpha(1.0);
}
