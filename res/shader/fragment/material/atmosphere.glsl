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
  // From within, a ray crosses the shell once: every layer it shows is the sky.
  bool outside = length(eye - origin) > rAtmo;
  if ((outside && !gl_FrontFacing) || air <= 0.0) discard;

  vec3 L = starDir;
  vec3 N = normalize(normal);
  vec3 V = normalize(pos - eye);
  vec3 ro = eye - origin;
  vec4 c;
  if (outside) {
    c = atmospherePlanet(V, ro, rPlanet, rAtmo, sky, haze, air);
  } else {
    // From within: the sky, the ground below the eye's own height its end (where the eye stands under the
    // sea-level sphere, over ground below it). The light it scatters in full, and as bright a sky hides
    // the stars beyond it, as an eye used to daylight sees them. The space fog lies beyond the air as well:
    // its light shows only through what the sky lets through, as the stars' does.
    float rClip = min(rPlanet, length(ro) * (1.0 - 1e-7));
    vec3 trans;
    vec4 atmo = atmospherePlanetSpan(V, ro, 1e30, rClip, rPlanet, rAtmo, sky, haze, air, trans);
    float lum = dot(atmo.xyz, vec3(0.2126, 0.7152, 0.0722));
    float a = max(atmo.w, saturate(lum * 15.0));
    vec4 fog = fogTo(pos);
    float through = 1.0 - a;
    float cover = 1.0 - through * fog.a;
    c = vec4((atmo.xyz + fog.rgb * through) / max(cover, 1e-4), cover);
  }
  // Drawn after the composite fogs the planet: from outside through the same fog at its own depth (the
  // haze with the star's glow in it, the clouds, the storms).
  if (outside) c.xyz = applyFog(c.xyz, pos);
  outColor = c;
  FRAGMENT_CORRECT_DEPTH;
}
