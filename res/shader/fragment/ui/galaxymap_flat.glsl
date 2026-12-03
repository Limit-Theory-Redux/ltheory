#include fragment

/* Galaxy map links and clouds (`vertex/galaxymap`): the color, at the
   interpolated alpha. */

flat in vec4 imm_color;
in float map_alpha;

void main() {
  outColor = vec4(imm_color.rgb, map_alpha);
}
