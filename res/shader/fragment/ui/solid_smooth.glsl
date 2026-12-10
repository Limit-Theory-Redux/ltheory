#include fragment

#include imm

/* A solid rectangle with smooth edges, for UI drawn through a transform (a
   rotated or tilted widget), where a thin rectangle filled by whole pixels
   would break up. Its quad is the rectangle padded; `imm_p` is the rectangle
   itself (x, y, w, h, in the pixels of `pos`). Edge coverage is measured in
   screen pixels (fwidth), so it stays about a pixel wide at any angle. */

void main() {
  vec2 inside = min(pos.xy - imm_p.xy, imm_p.xy + imm_p.zw - pos.xy);
  vec2 cover = clamp(inside / max(fwidth(pos.xy), vec2(1e-4)) + 0.5, 0.0, 1.0);
  outColor = vec4(imm_color.rgb, imm_color.a * cover.x * cover.y);
}
