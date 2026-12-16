#include fragment
#include math
#include gamma
#include color

// One round of the bloom (RenderCoreSystem:bloom runs three, each on a wider blur): Josh Parnell's two
// blooms from the original Limit Theory, "traditional HDR bloom" plus a "softening" that together make
// "a really nice HDR + slightly-dream-like effect" (dev log, April 2014).
//   spread  the blur's colour spread into the dark parts of the scene, in the blur's own hue
//   haze    the geometric average with the blur where the scene is dark: dark colours spread a little
//           (a haze, a bit of fake global illumination) and the detail stays
//   glow    the HDR glow round bright light, added: the blur by its luminance to the power 1.5 (a soft
//           threshold), its hue pulled toward `glowTint` by `glowTint.w` (a lens coating's colour)
#group 2
layout(std140) uniform Params {
    float spread;
    float haze;
    float glow;
    vec4 glowTint;
};
#group 3
uniform sampler2D src;
uniform sampler2D srcBlur;

vec3 normalum(vec3 x) {
  return x / max(lum(x), 1e-4);
}

void main() {
  vec3 c1 = max(texture(src, uv).xyz, vec3(0.0));
  vec3 c2 = max(texture(srcBlur, uv).xyz, vec3(0.0));
  float l1 = avg(c1);

  vec3 c = c1;
  vec3 dark = sqrt(c1 * c2);
  vec3 f1 = (c2 / max(avg(c2), 1e-8)) * (1.0 - exp(-1.25 * avg(c2))) * exp(-4.0 * c1);
  c = mix(c, c2, f1 * spread);
  c = mix(c, dark, exp(-l1) * haze);

  if (glow > 0.0) {
    vec3 hue = mix(normalum(c2), normalum(glowTint.xyz), glowTint.w);
    c += glow * hue * pow(lum(c2), 1.5);
  }

  outColor = vec4(c, 1.0);
}
