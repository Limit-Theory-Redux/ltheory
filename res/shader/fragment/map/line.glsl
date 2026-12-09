#include common

/* A map line (`include/map_line`): a core as wide as the line, a glow round it, round caps, and the
   style's moving dashes (flow) and pulse. */

in vec2 vLine;
in vec4 vColor;
flat in vec4 vStyle;
flat in vec2 vMeta;

layout(location = 0) out vec4 outColor;

void main() {
  float d = abs(vLine.x);
  float over = max(-vLine.y, vLine.y - vMeta.x);
  d = over > 0.0 ? length(vec2(d, over)) : d;
  float hw = 0.5 * vStyle.x;
  float core = (1.0 - smoothstep(hw - 0.5, hw + 0.8, d)) * 0.85;
  // The glow reaches a few pixels past a wide line (a belt), not as far again as it is wide.
  float sigma = max(2.0, min(hw * 2.2, hw * 0.5 + 5.0));
  float glow = exp(-d * d / (2.0 * sigma * sigma)) * 0.2;
  float a = core + glow;
  if (vStyle.z > 0.0) {
    float phase = fract((vLine.y - vMeta.y * vStyle.y) / vStyle.z);
    float dash = smoothstep(0.0, 0.12, phase) * (1.0 - smoothstep(0.42, 0.55, phase));
    a *= 0.3 + 0.95 * dash;
  }
  if (vStyle.w > 0.0) {
    a *= 1.0 + vStyle.w * (0.5 + 0.5 * sin(vMeta.y * 4.5));
  }
  outColor = vec4(vColor.rgb * vColor.a * a, 0.0);
}
