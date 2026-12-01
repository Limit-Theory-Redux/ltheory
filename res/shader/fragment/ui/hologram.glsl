#include fragment

/* The HUD's holograms, first pass (`Render/Hologram.lua`, vertex shader
   `hologram`): the faces glow where they are seen edge-on (a Fresnel rim,
   from the fill colour face-on to the rim colour edge-on) and the feature
   edges are lines in the rim colour. Drawn added together, front and back. */

in vec3 holoObj;
flat in vec4 holoEye;
flat in vec4 holoRim;
flat in vec4 holoFill;

void main() {
  float flash = 1.0 + holoEye.w * 1.5;
  if (holoRim.a > 0.5) {
    outColor = vec4(holoRim.rgb * holoFill.a * 0.5 * flash, 1.0);
    return;
  }
  vec3 n = normalize(normal);
  vec3 v = normalize(holoEye.xyz - holoObj);
  float fres = 1.0 - abs(dot(n, v));
  float a = (0.02 + 0.3 * pow(fres, 2.2)) * holoFill.a;
  outColor = vec4(mix(holoFill.rgb, holoRim.rgb, fres) * a * flash, 1.0);
}
