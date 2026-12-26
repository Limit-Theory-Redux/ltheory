#include fragment
#include fog
#include math
#include draw_block

/* -- A large berth's hologram ----------------------------------------------------------
   The lines of a station's large berth (BerthGuideSystem), on a mesh of `HoloLines`
   (vertex/guide_line): metres, the berth's inner end at the origin, +z out along it.
   A clean core with a faint glow, a soft light that runs in toward the hull, faded at the
   far end, near the eye and in the middle of the screen. Drawn additively.
   drawUser[0]: rgb colour, w strength
   drawUser[1]: x where the guide ends (mesh units), y a mesh unit (world units), z seconds (wrapped),
                w the half-angle round the middle of the view kept clear (its tangent)
----------------------------------------------------------------------------- */

#define color (drawUser[0].xyz)
#define strength (drawUser[0].w)
#define zEnd (drawUser[1].x)
#define unit (drawUser[1].y)
#define time (drawUser[1].z)
#define clear (drawUser[1].w)

// How far apart the lights that run in are, and how fast (metres, metres a second).
#define RUN_APART 420.0
#define RUN_SPEED 170.0

in vec3 objPos;
in float lineShare;

void main() {
  // `GLOW` in vertex/guide_line: the line itself takes a quarter of the quad.
  float across = abs(uv.y) * 4.0;
  float core = 1.0 - smoothstep(0.7, 1.3, across);
  float glow = 0.16 * pow2(max(0.0, 1.0 - across / 4.0));
  // A light with a short tail, running in along the guide.
  float run = fract((objPos.z + time * RUN_SPEED) / RUN_APART);
  float light = 0.7 + 0.8 * exp(-14.0 * run);
  float ends = 1.0 - smoothstep(zEnd * 0.8, zEnd, objPos.z);
  float eyeFade = smoothstep(15.0, 90.0, length(pos) / max(unit, 1e-9));
  // How far off the middle of the view.
  vec3 v = (mView * vec4(pos, 1.0)).xyz;
  float off = length(v.xy) / max(abs(v.z), 1e-9);
  float middle = clear > 0.0 ? smoothstep(0.5 * clear, clear, off) : 1.0;
  float k = uv.x * (core + glow) * lineShare * light * ends * eyeFade * middle * strength;
  outColor = vec4(applyFogLight(color * k, pos), 1.0);
}
