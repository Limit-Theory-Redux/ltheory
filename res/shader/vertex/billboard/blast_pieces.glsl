// The solid pieces a blast throws out (include/vacuum_blast, paired with effect/blast_pieces), as
// streaks: a strip per piece (StreakStrips.lua), its corners all at the piece's own place in the unit
// cube, which gives its heading, speed and size.
//
// Nothing slows a piece in vacuum and nothing but its own shine cools it, so each flies straight at
// its speed for ever, and its heat falls as a radiating body's does, the small ones' first. Cold, it
// only shows by the star's light, flashing as it tumbles.
#include vertex_scene
#include math
#include thermal_glow
#include streak
#include vacuum_blast

// The light of the piece, the same at all its corners.
flat out vec3 vShine;

const float NEAR_W = 1e-4;
// The narrowest streak drawn (pixels at 1080 lines): a narrower piece is dimmer instead.
const float LEAST_PX = 0.8;
// Metal hotter than this boils away.
const float BOILING = 3300.0;

float own(float a, float b, float c) {
  return fract(sin(dot(vertex_position, vec3(a, b, c)) + seed * 0.618) * 4375.85);
}

void main() {
  VS_BEGIN
  // Its heading: any way, or round the way the blast is thrown.
  float turn = vertex_position.x * TAU;
  float level = 2.0 * vertex_position.y - 1.0;
  if (throwShare >= SPLASH) {
    level = mix(0.04, 0.5, vertex_position.y * vertex_position.y);
  } else {
    level = mix(level, mix(0.35, 1.0, sqrt(vertex_position.y)), throwShare);
  }
  vec3 pole = throwShare > 0.0 ? throwWay : vec3(0.0, 1.0, 0.0);
  vec3 side = normalize(cross(pole, abs(pole.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
  vec3 other = cross(pole, side);
  vec3 way = pole * level + (side * cos(turn) + other * sin(turn)) * sqrt(max(1.0 - level * level, 0.0));
  if (throwShare <= 0.0) way = seedTurn(way);

  // The small ones are the fast ones.
  float small = vertex_position.z;
  float speed = FASTEST * (0.16 + 0.95 * small * small) * (0.7 + 0.6 * own(12.99, 78.23, 37.72));
  float width = pieceWidth * mix(1.0, 0.22, small);

  // Where it is, and where it was when the eye began to see this moment.
  float reach = blastReach();
  float before = max(reach - (LAST_REACH - FIRST_REACH) * shutter / max(life, 1e-3), FIRST_REACH);
  vec3 now = origin + way * (speed * size * reach);
  vec3 then = origin + way * (speed * size * before);
  vec4 c0 = mProj * (mView * vec4(now, 1.0));
  vec4 c1 = mProj * (mView * vec4(then, 1.0));

  // A radiating body's heat: its cube's inverse grows with time, the faster the thinner it is.
  float start = min(firstHeat, BOILING) * mix(0.75, 1.0, own(39.35, 11.14, 83.16));
  float cold = 1000.0 / start;
  float kelvin = 1000.0 * pow(cold * cold * cold + pieceCooling * age / mix(1.0, 0.25, small), -1.0 / 3.0);
  // Its glints: a face that turns through the star's light.
  float spin = own(26.65, 9.13, 51.37);
  float turned = 0.5 + 0.5 * sin(age * mix(3.0, 17.0, spin) + spin * 91.0);
  // Sheet metal flashes like a mirror; stone broken cold is rough and only waxes and wanes.
  float rough = 1.0 - smoothstep(2650.0, 3000.0, firstHeat);
  float glint = mix(0.9 * pow(turned, 24.0), 0.25 * turned * turned, rough);
  vec3 shine = thermalGlow(kelvin) * 2.2 + ubo_starLight.xyz * (0.05 + glint);

  float left = 1.0 - smoothstep(0.75, 1.0, blastShare() + 0.2 * own(61.7, 23.1, 7.7));
  if (c0.w < NEAR_W || left <= 0.0) {
    vShine = vec3(0.0);
    pos = now;
    gl_Position = vec4(0.0, 0.0, -2.0, 1.0);
    return;
  }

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
  vShine = shine * (spread * left * brightness);

  pos = mix(now, then, t);
  gl_Position = vec4(p / halfVp * ct.w, ct.z, ct.w);
  VS_END
}
