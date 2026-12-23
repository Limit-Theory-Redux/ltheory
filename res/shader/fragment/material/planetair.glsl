#include fragment
#include math
#include draw_block
#include planetgen/air

/* -- A baked planet's air, seen against space -----------------------------------
   The shell round a baked planet (`PlanetBaked`): the same scattering as
   its surface shader draws over the ground, here over the stars. Alpha
   blended, so the colour is divided by the cover it is blended with.
----------------------------------------------------------------------------- */

#define origin (mWorld[3].xyz)    // camera-relative position of the planet
#define rPlanet (drawScale.x)     // the body's scale

#group 1
layout(std140) uniform MaterialParams {
  vec3 atmoTint;     // the Rayleigh colour ((1, 1, 1) a blue sky)
  float atmoScale;   // atmosphere radius / planet radius
  float sunLight;    // the star's light (as the surface's)
  float airDensity;  // the air's thickness (1 Earth-like)
  float haze;        // Mie haze
  float airSteps;    // view samples
};

void main() {
  if (airDensity + haze <= 0.0) discard;

  vec3 rd = normalize(pos - eye);
  vec3 ro = (eye - origin) / rPlanet;
  float b = dot(ro, rd);
  float ro2 = dot(ro, ro);

  // Skip rays that miss the outer atmosphere sphere or only hit behind the eye.
  float cAtmo = ro2 - atmoScale * atmoScale;
  if (b * b - cAtmo <= 0.0 || (b >= 0.0 && cAtmo >= 0.0)) discard;

  // Skip rays occluded by the opaque planet disc (PlanetBaked already shades
  // atmosphere over the surface). Use a conservative inner radius inside the
  // unit IcoSphere(5) chords so limb transitions stay seamless.
  const float rInner = 0.995;
  float rInner2 = rInner * rInner;
  if (ro2 > rInner2 && b < 0.0 && b * b > ro2 - rInner2) discard;

  vec3 transmit;
  vec3 air = pgPlanetAir(rd, ro, starDir, atmoScale, atmoTint, airDensity, haze,
                         pgAirSteps(airSteps, pgFar(rPlanet, length(eye - origin))), transmit) * sunLight * starColor;
  float cover = 1.0 - dot(transmit, vec3(1.0 / 3.0));
  if (cover <= 1.0e-5 && max(air.r, max(air.g, air.b)) <= 1.0e-5) discard;
  float a = clamp(cover, 1.0e-3, 1.0);
  outColor = vec4(air / a, a);
  FRAGMENT_CORRECT_DEPTH;
}
