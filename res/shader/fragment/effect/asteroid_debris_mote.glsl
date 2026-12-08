// Asteroid field motes (AsteroidDebrisSystem, paired with vertex/asteroid_debris_mote):
// a soft line, brightest where the mote is now, added to the picture and dimmed
// by the fog in front of it.
#include fragment
#include fog
#include math

in vec3 moteLight;

void main() {
  float across = exp(-pow2(1.1 * uv.y));
  float ends = smoothstep(0.0, 0.15, uv.x) * smoothstep(1.0, 0.6, uv.x);
  float tailDim = mix(1.0, 0.35, uv.x);
  outColor = vec4(applyFogLight(moteLight * (across * ends * tailDim), pos), 1.0);
  FRAGMENT_CORRECT_DEPTH;
}
