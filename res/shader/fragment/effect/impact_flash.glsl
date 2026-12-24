#include fragment
#include math
#include glow_capsule
#include draw_block

// The flash of a shot striking, on a camera-facing quad (vertex/billboard/quad_draw): uv from -1 to 1
// across it. What was struck is vapour far hotter than white heat for a moment, a point brighter than the
// eye can take: a burnt out core, and round it the glare of its light in the eye. Drawn additively.
//   drawUser[0]: rgb colour, w brightness
//   drawUser[1]: x the quad's half size (vertex shader)

#define color (drawUser[0].xyz)
#define alpha (drawUser[0].w)

// The fog in front of the flash (rgb the light it adds, a how much shows through).
flat in vec4 vFog;

void main() {
  float r = length(uv);
  if (r >= 1.0) discard;
  float core = exp(-pow2(r * 11.0));
  float glare = exp(-7.0 * r) * pow2(1.0 - r);
  outColor = vec4((glowHot(color, 0.85) * core + glowHot(color, 0.25) * (0.5 * glare)) * (alpha * vFog.a), 0.0);
}
