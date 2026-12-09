#include fragment

/* Galaxy map halos and haze (`vertex/galaxymap`, additive): the light of
   `ui/point` (a tight core and a broad faint glow) on a quad 0.6 times the size
   `DrawEx.PointGlow` would use, scaled to match: its quad's outer part adds
   little light per quad at full cost, though where hundreds overlap their tails
   add up, so the tail is made a little stronger to keep that light. */

flat in vec4 imm_color;
in float map_alpha;

const float SHRINK = 0.6;
const float TAIL = 1.6;

void main() {
  float r = length(uv * 2.0 - 1.0);
  float rp = r * SHRINK;
  float light = exp(-258.0 * max(0.0, rp - 0.01)) + TAIL * 0.1 * exp(-pow(8.0 * rp, 0.75));
  light *= 1.0 - smoothstep(0.8, 1.0, r);
  outColor = vec4(2.0 * imm_color.rgb * light * map_alpha, 1.0);
}
