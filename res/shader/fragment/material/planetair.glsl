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
  vec3 rd = normalize(pos - eye);
  vec3 transmit;
  vec3 air = pgPlanetAir(rd, (eye - origin) / rPlanet, starDir, atmoScale, atmoTint, airDensity, haze,
                         pgAirSteps(airSteps, pgFar(rPlanet, length(eye - origin))), transmit) * sunLight;
  float a = clamp(1.0 - dot(transmit, vec3(1.0 / 3.0)), 1.0e-3, 1.0);
  outColor = vec4(air / a, a);
  FRAGMENT_CORRECT_DEPTH;
}
