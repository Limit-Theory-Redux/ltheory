#include fragment
#include deferred
#include draw_block
#include cloak

#group 1
layout(std140) uniform MaterialParams {
  vec3 color;
};

void main() {
  // Unlit, and every G-buffer output defined: a shader that writes only outColor leaves the
  // other attachments of an MRT pass undefined (GL drivers copy the color into them, wgpu
  // leaves them alone), which used to make debug boxes black on GL.
  vec3 c = color;
  float materialId = Material_NoShade;
  applyCloak(c, normal, materialId);
  setAlbedo(c);
  setAlpha(1.0);
  setMaterial(materialId);
  setDepth();
  FRAGMENT_CORRECT_DEPTH;
}
