// The solid pieces a blast throws out (include/vacuum_blast, paired with effect/blast_pieces): a strip
// per piece (StreakStrips.lua), its corners all at the piece's own place in the unit cube, which gives
// its heading, speed and size.
//
// Nothing slows a piece in vacuum and nothing but its own shine cools it, so each flies straight at
// its speed for ever, and its heat falls as a radiating body's does, the small ones' first. Cold, it
// only shows by the star's light, on the faces it turns to it.
#include vertex_scene
#include math
#include thermal_glow
#include flying_piece_vertex
#include vacuum_blast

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
  // What shatters breaks into a few large pieces and many small ones.
  float width = pieceWidth * mix(0.16, 1.25, pow(1.0 - small, 2.5));

  // Where it is, and where it was when the eye began to see this moment.
  float reach = blastReach();
  float before = max(reach - (LAST_REACH - FIRST_REACH) * shutter / max(life, 1e-3), FIRST_REACH);
  vec3 now = origin + way * (speed * size * reach);
  vec3 then = origin + way * (speed * size * before);

  // A radiating body's heat: its cube's inverse grows with time, the faster the thinner it is.
  float start = min(firstHeat, BOILING) * mix(0.75, 1.0, own(39.35, 11.14, 83.16));
  float cold = 1000.0 / start;
  float kelvin = 1000.0 * pow(cold * cold * cold + pieceCooling * age / mix(1.0, 0.25, small), -1.0 / 3.0);
  // Stone broken cold, else metal: torn plates, the hottest of them molten drops.
  float kind = firstHeat < 2800.0 ? PIECE_STONE : kelvin > 1750.0 ? PIECE_DROP : PIECE_METAL;
  // It tumbles for ever as it was struck, the small ones faster.
  float a = own(26.65, 9.13, 51.37), b = own(47.11, 31.7, 5.93);
  vec3 axis = normalize(vec3(a, b, fract(a * 7.0 + b * 13.0)) - 0.5 + vec3(0.0, 1e-3, 0.0));
  float angle = TAU * b + age * mix(1.5, 11.0, small) * mix(0.5, 1.5, a);

  float left = 1.0 - smoothstep(0.75, 1.0, blastShare() + 0.2 * own(61.7, 23.1, 7.7));
  pos = now;
  piecePlace(vertex_uv, now, then, width, kind, a, axis, angle, thermalGlow(kelvin) * (2.2 * brightness), left);
  VS_END
}
