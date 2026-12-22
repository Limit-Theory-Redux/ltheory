#include fragment
#include deferred
#include draw_block
#include cloak

#group 1
layout(std140) uniform MaterialParams {
  vec3 color;
};

void main() {
  // Windows and running lights share the batch but never follow thrust.
  vec3 light = color;
  if (uv.y >= 6.0) {
    float heat = drawUser[0].y;
    float thrust = clamp(drawUser[0].z, 0.0, 1.6);
    float power = 0.45 + 0.84 * heat + 1.42 * heat * heat + 0.46 * thrust;
    light = mix(color, vec3(1.0), heat * heat * 0.54) * power * uv.x;
  }
  float materialId = Material_NoShade;
  applyCloak(light, normal, materialId);
  setAlbedo(light);
  setAlpha(1.0);
  setMaterial(materialId);
  setDepth();
  FRAGMENT_CORRECT_DEPTH;
}
