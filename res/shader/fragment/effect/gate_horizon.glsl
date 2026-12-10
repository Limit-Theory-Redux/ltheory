#include fragment
#include fog
#include math
#include draw_block
#include wormhole_sky

/* -- A gate's event horizon ---------------------------------------------------------
   The surface a ship flies through in a working gate's mouth (GateGuideSystem), on a
   disc (vertex/wvp) of the mouth's radius: uv.x the angle round it (0..1), uv.y the
   distance from its centre (0..1). A membrane of gas spiralling in toward the centre,
   a thin bright photon ring just inside the rim, and through it the sky of the system
   it leads to, lensed: what lies ahead of the eye seen through the middle, crowding
   toward the rim. Faded near the eye, so a ship flying through is not dazzled. Drawn
   additively: it brightens what is behind it, never hides it.
   drawUser[0]: rgb the gas's colour, w strength
   drawUser[1]: xyz the gate's right axis, w seconds (wrapped)
   drawUser[2]: xyz the gate's up axis, w a mouth radius (world units)
   drawUser[3]: xyz the gate's forward axis (into the system), w the far sky's seed
----------------------------------------------------------------------------- */

#define gasColor (drawUser[0].xyz)
#define strength (drawUser[0].w)
#define axisRight (drawUser[1].xyz)
#define time (drawUser[1].w)
#define axisUp (drawUser[2].xyz)
#define mouthRadius (drawUser[2].w)
#define axisForward (drawUser[3].xyz)
#define skySeed (drawUser[3].w)

void main() {
  float r = clamp(uv.y, 0.0, 1.0);
  float a = uv.x * TAU;

  // The gas: noise in a frame that spirals in and turns, so its streaks wind toward the centre.
  float swirl = a + 2.6 * log(r + 0.08) - time * 0.35;
  vec3 q = vec3(cos(swirl) * (1.0 + r), sin(swirl) * (1.0 + r), r * 2.5 - time * 0.12);
  float gas = wsFbm(q * 1.7);
  float streaks = smoothstep(0.35, 0.85, gas);
  // Brighter toward the rim, dimmer and deeper toward the middle.
  float body = mix(0.08, 0.55, r * r) * (0.35 + 1.1 * streaks);
  // The photon ring just inside the rim, flickering a little round it.
  float ring = exp(-pow((r - 0.955) / 0.022, 2.0)) * (0.8 + 0.4 * wsNoise(vec3(a * 3.0, time * 1.3, 0.0)));
  // Off at the very rim: the membrane meets the field rim of the ring.
  float edge = 1.0 - smoothstep(0.985, 1.0, r);

  // The far sky through it: the view direction in the gate's frame, bent toward the axis more near
  // the rim (what lies behind the gate's sides crowds there), seen from either side.
  vec3 v = normalize(pos);
  vec3 local = vec3(dot(v, axisRight), dot(v, axisUp), dot(v, axisForward));
  local.z = abs(local.z);
  vec2 disc = vec2(cos(a), sin(a)) * r;
  vec3 d = normalize(vec3(local.xy + disc * (0.6 + 1.8 * r * r), local.z));
  vec3 sky = wsStars(d, skySeed) * (1.0 - r * r) * 1.6;

  float eyeFade = smoothstep(0.15, 1.2, length(pos) / max(mouthRadius, 1e-6));
  vec3 c = (gasColor * (body + ring * 2.2) + sky) * edge * eyeFade * strength;
  outColor = vec4(applyFogLight(c, pos), 1.0);
  FRAGMENT_CORRECT_DEPTH;
}
