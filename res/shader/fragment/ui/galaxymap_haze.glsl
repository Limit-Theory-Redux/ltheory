#include fragment

/* The galaxy map's haze (`vertex/galaxymap`, additive): the broad faint light of
   `ui/galaxymap_glow` without its tight core, which would draw a dot in the
   middle of each cell, where no system is. */

flat in vec4 imm_color;
in float map_alpha;

const float SHRINK = 0.6;
const float TAIL = 1.6;

void main() {
  float r = length(uv * 2.0 - 1.0);
  float light = TAIL * 0.1 * exp(-pow(8.0 * r * SHRINK, 0.75));
  light *= 1.0 - smoothstep(0.8, 1.0, r);
  outColor = vec4(2.0 * imm_color.rgb * light * map_alpha, 1.0);
}
