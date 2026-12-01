#include fragment
#include math
#include color
#include noise
#include scattering2
#include draw_block
#include space_fog

#define origin (mWorld[3].xyz)    // camera-relative position of the planet
#define rPlanet (drawScale.x)     // the body's scale
#define rAtmo (rPlanet * atmoScale) // follows the body's scale when it changes

#group 1
layout(std140) uniform MaterialParams {
  float atmoScale;  // atmosphere radius / planet radius
};

// The local nebula and dust clouds in front of each pixel (light/volfog's
// second output: rgb their light, a their transmittance), at a quarter of the
// resolution; bound by RenderCoreSystem for the alpha pass.
#group 3
uniform sampler2D texClouds;

void main() {
  // One layer of the shell: its outside seen from outside, its inside from
  // within. The shell is drawn without culling, and its far side, behind the
  // planet's faceted silhouette, passed the depth test in some pixels and not
  // in others: those got the atmosphere twice, dark facets along the limb.
  bool outside = length(eye - origin) > rAtmo;
  if (gl_FrontFacing != outside) discard;

  vec3 L = starDir;
  vec3 N = normalize(normal);
  vec3 V = normalize(pos - eye);
  vec4 atmo = atmosphereDefault(V, eye - origin, rPlanet, rAtmo);
  float depth = length(pos - eye);
  float a = exp(-max(0.0, depth / (1.0e6) - 1.0) / 0.01);
  a = 1.0;
  vec4 c = a * vec4(atmo.xyz, atmo.w);
  // Drawn after the composite fogs the planet: into the same haze, with the
  // star's glow in it that the sky round the planet has too (without it the
  // limb is a dark outline against the glowing haze).
  c.xyz = spaceFog(c.xyz, V, depth) + spaceFogGlow(V, depth);
  // And through the local clouds in front of it, like the planet behind it
  vec4 clouds = texture(texClouds, gl_FragCoord.xy / ubo_viewport.zw);
  c.xyz = c.xyz * clouds.a + clouds.rgb;
  outColor = c;
  FRAGMENT_CORRECT_DEPTH;
}
