#include fragment
#include fog
#include math
#include draw_block

// A storm's discharge (vertex/storm_bolt): a white-hot channel in the colour of the storm's lightning,
// in a faint glow of the gas right round it; additive, dimmed by the storm in front of it.
//   drawUser[0]: rgb the lightning's colour, w brightness
//   drawUser[1]: rgb the gas's round it, w how far it has grown

#define boltColor (drawUser[0].xyz)
#define brightness (drawUser[0].w)
#define litColor (drawUser[1].xyz)

in vec4 bolt;
in float shine;

void main() {
  float x2 = bolt.x * bolt.x;
  float channel = 3.0 * bolt.z / bolt.y * exp(-x2 / (bolt.y * bolt.y));
  // Fading out to the ribbon's edge
  float edge = 1.0 - x2 / (bolt.w * bolt.w);
  float glow = 0.10 / (1.0 + x2 / (16.0 * bolt.z * bolt.z + bolt.y * bolt.y)) * edge * edge;
  float light = shine * brightness * (channel + glow);
  vec3 c = boltColor * min(light * light, 3.0) + litColor * min(light, 0.5);
  outColor = vec4(applyFogLight(c, pos), 1.0);
  FRAGMENT_CORRECT_DEPTH;
}
