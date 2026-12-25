// The drops and chips a laser drives out of rock (include/rock_spray, paired with effect/blast_pieces):
// a strip per piece (StreakStrips.lua), its corners all at the piece's own place in the unit cube. Each strip is one piece after another: when one has been followed long enough the next leaves
// the spot, on a way and at a speed of its own.
#include vertex_scene
#include math
#include thermal_glow
#include flying_piece_vertex
#include rock_spray

// The share of the pieces that are stone, not melt, and how much wider and slower stone is.
const float STONE = 0.3;
const float STONE_WIDTH = 2.0;
const float STONE_SPEED = 0.4;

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
  if (born < 0.0 || age < offFor || pick > 0.3 + 0.7 * bout(born)) { pos = spot; pieceNone(); return; }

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

  // A radiating body's heat: its cube's inverse grows with time, the faster the thinner it is.
  float start = hottest * mix(0.72, 1.0, pick) * mix(1.0, 0.36, stone);
  float cold = 1000.0 / start;
  float kelvin = 1000.0 * pow(cold * cold * cold + dropCooling * age / (0.3 + 0.7 * small), -1.0 / 3.0);
  // Its light as the eye takes molten rock: orange to yellow, and dark once it has set.
  vec3 glow = thermalGlow(kelvin);
  glow.g = max(glow.g, glow.r * mix(0.16, 0.5, smoothstep(1200.0, 2800.0, kelvin)));
  glow.b = max(glow.b, glow.r * mix(0.01, 0.14, smoothstep(1500.0, 3000.0, kelvin)));
  glow *= smoothstep(950.0, 1500.0, kelvin);
  // Each is lost from sight at an age of its own.
  float left = 1.0 - smoothstep(0.55, 1.0, age / followed + 0.3 * at.x);
  // The stone tumbles; a drop is round whichever way it turns.
  vec3 axis = normalize(vec3(at.x, pick, size) - 0.5 + vec3(0.0, 1e-3, 0.0));
  float angle = TAU * pick + age * mix(1.5, 12.0, at.y);
  pos = now;
  piecePlace(vertex_uv, now, then, width, stone > 0.5 ? PIECE_STONE : PIECE_DROP, pick, axis, angle,
             glow * (5.0 * brightness), left);
  VS_END
}
