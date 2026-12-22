#include fragment
#include deferred
#include draw_block
#include cloak

#group 1
layout(std140) uniform MaterialParams {
  vec3 color;
};

void main() {
  // Spatial phase hash from local beacon position so different beacons on a
  // station flash in staggered aviation-strobe cadence instead of in unison.
  vec3 cell = floor(vertPos * 0.65 + vec3(0.5));
  float phase = fract(sin(dot(cell, vec3(12.9898, 78.233, 37.719))) * 43758.5453);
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
