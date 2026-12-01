#include fragment
#include math
#include noise
#include draw_block

// An engine's exhaust plume, on an axis billboard (vertex/billboard/axis_draw): uv.x across it,
// uv.y along it (-1 at the nozzle, 1 at the tip). A white-hot core that narrows away from the
// nozzle inside a softer envelope in the engine's colour, faint shock diamonds in the core, a
// little flicker; drawn additively. Its length and brightness follow the throttle (the caller
// sizes it; `throttle` dims it).
//   drawUser[0]: rgb the engine's colour, w throttle (0 .. 1)
//   drawUser[1]: xy size (half width, half length) for the vertex shader, z seconds (wrapped)

#define engineColor (drawUser[0].xyz)
#define throttle (drawUser[0].w)
#define time (drawUser[1].z)

void main() {
  float t = uv.y * 0.5 + 0.5;  // 0 at the nozzle, 1 at the tip
  float x = uv.x;
  float flicker = 0.9 + 0.1 * noise(vec2(floor(time * 30.0), floor(t * 6.0)));
  float coreWidth = mix(0.32, 0.06, t);
  float core = exp(-(x * x) / (coreWidth * coreWidth)) * pow(max(1.0 - t, 0.0), 1.6);
  float envelopeWidth = mix(0.75, 0.35, t);
  float envelope = exp(-(x * x) / (envelopeWidth * envelopeWidth)) * pow(max(1.0 - t, 0.0), 2.4);
  float diamonds = 1.0 + 0.35 * max(0.0, sin(t * 28.0 - time * 3.0)) * step(t, 0.6);
  vec3 c = engineColor * envelope * 2.5 + mix(engineColor, vec3(1.0), 0.65) * core * diamonds * 4.0;
  c *= flicker * (0.25 + 0.75 * throttle);
  outColor = vec4(c, 1.0);
  FRAGMENT_CORRECT_DEPTH;
}
