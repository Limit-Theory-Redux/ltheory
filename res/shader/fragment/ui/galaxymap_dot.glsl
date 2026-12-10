#include fragment

/* Galaxy map dots (`vertex/galaxymap`): a disc filling 0.75 of the quad with a
   soft edge, as `ui/circle` draws a system; its color scaled by `area.w`
   (normal systems twice as bright, as `ui/circle`; small dots as they are). */

flat in vec4 imm_color;
in float map_alpha;

#group 2
layout(std140) uniform Params {
  vec4 rot;
  vec4 fit;
  vec4 box;
  vec4 area;
  vec4 mode;
  vec4 dots;
};

void main() {
  float r = length(uv * 2.0 - 1.0);
  float alpha = exp(-pow(max(0.0, r - 0.75) / 0.18, 4.0));
  if (alpha < 0.004) discard;
  outColor = vec4(min(vec3(1.0), area.w * imm_color.rgb), map_alpha * alpha);
}
