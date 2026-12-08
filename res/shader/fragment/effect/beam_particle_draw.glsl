#include fragment
#include fog
#include math
#include noise
#include draw_block

// A particle beam, on an axis billboard (vertex/billboard/axis_draw, mesh from 0 to 1 along):
// uv.x across it, uv.y from the muzzle (0) to the target (1). A hot hairline core, two strands
// wound round it in a helix, and bright motes that stream from muzzle to target; additive.
//   drawUser[0]: rgb colour, w brightness
//   drawUser[1]: xy size (half width, length), z seed, w seconds (wrapped)

#define color (drawUser[0].xyz)
#define alpha (drawUser[0].w)
#define size (drawUser[1].xy)
#define seed (drawUser[1].z)
#define time (drawUser[1].w)

vec3 hot(vec3 c, float whiteness) {
  vec3 h = mix(c, vec3(1.0), whiteness);
  return h * (h / max(avg(h), 1e-3));
}

void main() {
  float x = uv.x;
  float travel = saturate(uv.y);
  // Distance along the beam in half widths, so the pattern keeps its pitch at any length.
  float along = travel * size.y / max(size.x, 1e-6);
  float ends = smoothstep(0.0, 0.01, travel) * (1.0 - smoothstep(0.985, 1.0, travel));

  float core = exp(-pow2(x * 16.0));
  float sheath = exp(-pow2(x * 3.0));
  float phase = along * 0.9 - time * 24.0 + seed;
  float s1 = 0.45 * sin(phase);
  float s2 = 0.45 * sin(phase + PI);
  // A strand is brighter on the near side of its turn (cos > 0).
  float strand1 = exp(-pow2((x - s1) * 12.0)) * (0.55 + 0.45 * cos(phase));
  float strand2 = exp(-pow2((x - s2) * 12.0)) * (0.55 + 0.45 * cos(phase + PI));
  // Motes: cells along the beam that run toward the target.
  float cell = along * 0.35 - time * 60.0;
  float mote = step(0.7, noise(floor(cell) + seed * 3.0)) * exp(-pow2((fract(cell) - 0.5) * 6.0))
             * exp(-pow2((x - 0.6 * (noise(floor(cell) * 1.7) - 0.5)) * 8.0));

  vec3 c = hot(color, 0.85) * core * 2.4 + color * sheath * 0.35
         + hot(color, 0.4) * (strand1 + strand2) * 1.1 + hot(color, 0.7) * mote * 1.6;
  outColor = vec4(applyFogLight(c * alpha * ends, pos), 1.0);
  FRAGMENT_CORRECT_DEPTH;
}
