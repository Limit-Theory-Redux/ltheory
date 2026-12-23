#include fragment
#include math
#include color

// The anamorphic streaks, added to the frame before the tone curve: in part the light's own colour, in part
// the lens coating's, and never brighter than `limit`, however bright the light.
#group 2
layout(std140) uniform Params {
  vec4 coating;     // its colour; w: its share
  float strength;
  float limit;      // exposed light
  float exposure;   // the tone curve's
};
#group 3
uniform sampler2D src;

void main() {
  vec3 c = max(texture(src, uv).xyz, vec3(0.0)) * strength;
  float l = lum(c);
  if (l < 1e-5) discard;
  c = mix(c, coating.rgb / max(lum(coating.rgb), 1e-4) * l, coating.w);
  outColor = vec4(c * limit / (limit + l) / max(exposure, 1e-4), 1.0);
}
