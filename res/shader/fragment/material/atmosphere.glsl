#include fragment
#include math
#include color
#include noise
#include scattering2
#include draw_block
#include space_fog
#include fog

#define origin (mWorld[3].xyz)    // camera-relative position of the planet
#define rPlanet (drawScale.x)     // the body's scale
#define rAtmo (rPlanet * atmoScale) // follows the body's scale when it changes

#group 1
layout(std140) uniform MaterialParams {
  vec3 sky;         // its Rayleigh scattering by colour (Earth's 1, 1, 1)
  float atmoScale;  // atmosphere radius / planet radius
  float haze;       // dust and droplets (Mie)
  float air;        // how thick it is (0: none)
};

void main() {
  // One layer of the shell: its outside seen from outside, its inside from
  // within. The shell is drawn without culling, and its far side, behind the
  // planet's faceted silhouette, passed the depth test in some pixels and not
  // in others: those got the atmosphere twice, dark facets along the limb.
  bool outside = length(eye - origin) > rAtmo;
  if (gl_FrontFacing != outside || air <= 0.0) discard;

  vec3 L = starDir;
  vec3 N = normalize(normal);
  vec3 V = normalize(pos - eye);
  vec4 atmo = atmospherePlanet(V, eye - origin, rPlanet, rAtmo, sky, haze, air);
  vec4 c = atmo;
  // Drawn after the composite fogs the planet: through the same fog at its
  // own depth (the haze with the star's glow in it, the clouds, the storms).
  c.xyz = applyFog(c.xyz, pos);
  outColor = c;
  FRAGMENT_CORRECT_DEPTH;
}
