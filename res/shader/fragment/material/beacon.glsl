#include fragment
#include deferred
#include draw_block
#include cloak

#group 1
layout(std140) uniform MaterialParams {
  vec3 color;
};

void main() {
  // Per-beacon phase passed via uv.y by MeshBuilder so each fixture flashes
  // cleanly as one unit without splitting across spatial grid boundaries.
  float phase = uv.y;
  float cycle = fract(shaderTime * 0.42 + phase);

  // Crisp double-pulse navigation strobe over a dim standby ember
  float pulse1 = exp(-pow((cycle - 0.12) / 0.045, 2.0));
  float pulse2 = exp(-pow((cycle - 0.28) / 0.045, 2.0)) * 0.85;
  float glow = 0.22 + 1.85 * max(pulse1, pulse2);

  vec3 lit = color * glow;
  float materialId = Material_NoShade;
  applyCloak(lit, normal, materialId);

  setAlbedo(lit);
  setAlpha(1.0);
  setMaterial(materialId);
  setDepth();
  FRAGMENT_CORRECT_DEPTH;
}
