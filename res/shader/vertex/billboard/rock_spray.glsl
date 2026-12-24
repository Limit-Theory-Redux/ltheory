// The drops and chips a laser drives out of rock (include/rock_spray, paired with effect/blast_pieces),
// as streaks: a strip per piece (StreakStrips.lua), its corners all at the piece's own place in the unit
// cube. Each strip is one piece after another: when one has been followed long enough the next leaves
// the spot, on a way and at a speed of its own.
#include vertex_scene
#include math
#include thermal_glow
#include streak
#include rock_spray

// The light of the piece, the same at all its corners.
flat out vec3 vShine;

const float NEAR_W = 1e-4;
// The narrowest streak drawn (pixels at 1080 lines): a narrower piece is dimmer instead.
const float LEAST_PX = 0.8;
// The share of the pieces that are stone, not melt, and how much wider and slower stone is.
const float STONE = 0.3;
const float STONE_WIDTH = 2.0;
const float STONE_SPEED = 0.4;

void nothing() {
  vShine = vec3(0.0);
  pos = spot;
  gl_Position = vec4(0.0, 0.0, -2.0, 1.0);
}

void main() {
  VS_BEGIN
  // Which piece of its strip flies now, and for how long.
  float turns = onFor / followed + fract(vertex_position.x * 7.31 + vertex_position.z * 3.17);
  float piece = floor(turns);
  float age = (turns - piece) * followed;
  float born = onFor - age;
  vec3 at = fract(vertex_position * 91.7 + vec3(0.7549, 0.5698, 0.4301) * (piece + 1.0) + seed * 0.137);
  float pick = fract(sin(dot(at, vec3(12.99, 78.23, 37.72))) * 4375.85);
  float size = fract(sin(dot(at, vec3(39.35, 11.14, 83.16))) * 4375.85);

  // It left while the laser was on, in one of the rock's bouts.
  if (born < 0.0 || age < offFor || pick > 0.3 + 0.7 * bout(born)) { nothing(); return; }

  // The drops ride the vapour, close round the way out; the chips burst off all round it.
  float stone = step(at.z, STONE);
  float small = size * size;
  float level = mix(1.0 - 0.32 * at.y * at.y, 1.0 - 0.75 * at.y, stone);
  float turn = at.x * TAU;
  vec3 side = normalize(cross(outward, abs(outward.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
  vec3 other = cross(outward, side);
  vec3 way = outward * level + (side * cos(turn) + other * sin(turn)) * sqrt(max(1.0 - level * level, 0.0));
  float speed = fastest * mix(0.35 + 0.65 * (1.0 - small), STONE_SPEED * (0.3 + 0.7 * pick), stone);
  float width = dropWidth * mix(0.3 + 0.7 * small, STONE_WIDTH * (0.25 + 0.75 * small), stone);

  // Where it is, and where it was when the eye began to see this moment. The spot has moved on since.
  vec3 from = spot - spotMoves * age;
  vec3 now = from + way * (speed * age);
  vec3 then = from + way * (speed * max(age - shutter, 0.0));
  vec4 c0 = mProj * (mView * vec4(now, 1.0));
  vec4 c1 = mProj * (mView * vec4(then, 1.0));
  if (c0.w < NEAR_W) { nothing(); return; }

  // A radiating body's heat: its cube's inverse grows with time, the faster the thinner it is.
  float start = hottest * mix(0.72, 1.0, pick) * mix(1.0, 0.36, stone);
  float cold = 1000.0 / start;
  float kelvin = 1000.0 * pow(cold * cold * cold + dropCooling * age / (0.3 + 0.7 * small), -1.0 / 3.0);
  // Rough stone turns through the star's light: brighter and darker, never a mirror's flash.
  float glint = 0.5 + 0.5 * sin(age * mix(3.0, 15.0, at.y) + pick * 91.0);
  vec3 shine = thermalGlow(kelvin) * 5.0 + ubo_starLight.xyz * (0.04 + 0.30 * glint * glint * glint);

  vec2 halfVp = 0.5 * ubo_viewport.zw;
  float tMax = streakCut(c0, c1, NEAR_W);
  float t, tn;
  streakAt(vertex_uv.x, tMax, 1.0, t, tn);
  vec4 ct = mix(c0, c1, t);
  vec4 cn = mix(c0, c1, tn);
  float truePx = width * mProj[1][1] / c0.w * halfVp.y;
  float drawnPx = max(truePx, LEAST_PX * ubo_viewport.w / 1080.0);
  vec2 p = streakCorner(ct.xy / ct.w * halfVp, cn.xy / cn.w * halfVp, t, tn, vertex_uv, drawnPx * 1.8);
  // A narrow piece's light and a long streak's are spread over more pixels than they fill.
  vec4 end = mix(c0, c1, tMax);
  float lengthPx = distance(c0.xy / c0.w, end.xy / end.w) * halfVp.y;
  float spread = sqrt(min(truePx / drawnPx, 1.0)) * pow(drawnPx * 3.0 / (drawnPx * 3.0 + lengthPx), 0.4);
  // Each is lost from sight at an age of its own.
  float left = 1.0 - smoothstep(0.55, 1.0, age / followed + 0.3 * at.x);
  vShine = shine * (spread * left * brightness);

  pos = mix(now, then, t);
  gl_Position = vec4(p / halfVp * ct.w, ct.z, ct.w);
  VS_END
}
