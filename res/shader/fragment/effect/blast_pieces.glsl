#include fragment
#include fog
#include math
#include view_block
#include lattice_noise
#include flying_piece

// The solid pieces a blast or a laser throws out (include/flying_piece), over what lies behind them.

flat in vec4 pieceWay;
flat in vec4 pieceBody;
flat in vec4 pieceGlow;
flat in vec3 pieceSun;
flat in vec3 pieceX;
flat in vec3 pieceY;
flat in vec3 pieceZ;
flat in vec3 pieceStar;
in vec3 pieceAt;

// The flat faces of a stone or a plate.
#define FACES 11
// What broken rock and bare metal send back of the light, and what reaches their dark sides.
const vec3 ROCK = vec3(0.17, 0.155, 0.14);
const vec3 METAL = vec3(0.20, 0.21, 0.225);
const float DARK_SIDE = 0.05;
// The moments of a frame a moving body is seen at.
#define MOMENTS 6
// From this radius on it is drawn as a body (pixels), and fully from the second.
const vec2 BODY_PX = vec2(1.6, 3.5);

float ownNumber(float i) { return fract(sin(i * 12.9898 + pieceBody.w * 78.233) * 4375.8545); }

// How far through the body the ray at `q` (radii off its middle) goes; `n` the face it meets and `at` where,
// in the body's frame.
float through(vec2 q, out vec3 n, out vec3 at) {
  vec3 from = pieceX * q.x + pieceY * q.y;
  if (pieceBody.z == PIECE_DROP) {
    float z2 = 1.0 - dot(q, q);
    n = from + pieceZ * sqrt(max(z2, 0.0));
    at = n;
    return z2 > 0.0 ? 2.0 * sqrt(z2) : 0.0;
  }
  // Longer one way than another; a plate is thin.
  vec3 shape = pieceBody.z == PIECE_METAL ? vec3(1.0, 0.35 + 0.5 * ownNumber(3.0), 0.09)
                                          : vec3(1.0, 0.65 + 0.3 * ownNumber(3.0), 0.5 + 0.3 * ownNumber(4.0));
  float top = 1e3, bottom = -1e3;
  n = pieceZ;
  for (int i = 0; i < FACES; i++) {
    // Spread evenly over all directions, then each pushed off its place and in or out.
    float fi = float(i), y = 1.0 - 2.0 * (fi + 0.5) / float(FACES), turn = fi * 2.39996;
    float r = sqrt(max(1.0 - y * y, 0.0));
    vec3 f = normalize(vec3(r * cos(turn), r * sin(turn), y)
                       + 0.55 * (vec3(ownNumber(fi + 11.0), ownNumber(fi + 31.0), ownNumber(fi + 53.0)) - 0.5)) / shape;
    float room = 0.6 + 0.28 * ownNumber(fi + 71.0) - dot(f, from), slope = dot(f, pieceZ);
    if (slope > 1e-4) {
      if (room / slope < top) { top = room / slope; n = f; }
    } else if (slope < -1e-4) bottom = max(bottom, room / slope);
    else if (room < 0.0) return 0.0;
  }
  n = normalize(n);
  at = from + pieceZ * top;
  return max(top - bottom, 0.0);
}

// The light of the body's skin at `at`, facing `n`.
vec3 skin(vec3 n, vec3 at) {
  float px = pieceBody.x;
  float grain = 0.5, fine = smoothstep(6.0, 18.0, px);
  if (fine > 0.0) {
    ivec3 base = ivec3(int(pieceBody.w * 997.0), 0, 0);
    grain = mix(0.5, 0.6 * smoothValueNoise3(base, at * 4.0 + 20.0, 0x71c3u)
                   + 0.4 * smoothValueNoise3(base, at * 11.0 + 40.0, 0x2ad1u), fine);
    // Broken stone isn't smooth: the grain tilts its faces a little.
    vec3 tilt = vec3(grain - 0.5, smoothValueNoise3(base, at.yzx * 9.0 + 30.0, 0x5be7u) - 0.5, 0.5 - grain);
    n = normalize(n + tilt * (pieceBody.z == PIECE_STONE ? 0.7 : 0.2) * fine);
  }
  float facing = max(dot(n, pieceStar), 0.0);
  bool metal = pieceBody.z == PIECE_METAL;
  vec3 c = (metal ? METAL : ROCK) * (0.55 + 0.9 * grain) * (facing + DARK_SIDE);
  // A plate catches the star like a dull mirror as it turns.
  if (metal) c += METAL * 3.0 * pow(max(dot(n, normalize(pieceStar + pieceZ)), 0.0), 40.0);
  return pieceSun * c + pieceGlow.xyz * (0.7 + 0.6 * grain);
}

void main() {
  vec2 p = pieceAt.xy / pieceAt.z;
  vec2 way = pieceWay.zw - pieceWay.xy;
  float far = length(way), R = pieceBody.y;
  vec2 along = far > 1e-3 ? way / far : vec2(1.0, 0.0);
  vec2 off = p - pieceWay.xy;
  float s = dot(off, along), a = abs(dot(off, vec2(-along.y, along.x)));

  // The share of the time its disc was over this pixel (the pixel's own width counted in).
  float halfChord = sqrt(max(R * R - min(a, R) * min(a, R), 0.0));
  float held = max(min(s + halfChord, far + 0.5) - max(s - halfChord, -0.5), 0.0) / (far + 1.0);
  held *= clamp(R - a + 0.5, 0.0, 1.0);

  // As a body it is seen at a few moments of the frame, near enough to each other to run into one blurred
  // body; when it goes further than that in a frame it is a streak.
  float body = smoothstep(BODY_PX.x, BODY_PX.y, pieceBody.x) * (1.0 - smoothstep(2.0, 3.5, far / R));
  vec3 n = pieceZ, at = pieceZ;
  vec4 c = vec4(0.0);
  if (body > 0.0) {
    int moments = far < 0.15 * R || far < 1.0 ? 1 : MOMENTS;
    for (int i = 0; i < MOMENTS; i++) {
      if (i >= moments) break;
      float deep = through((off - way * (float(i) + 0.5) / float(moments)) / R, n, at);
      if (deep > 0.0) c += vec4(skin(n, at), 1.0) * clamp(deep * R * 0.5, 0.0, 1.0);
    }
    c *= body / float(moments);
  }
  if (body < 1.0 && held > 0.0) {
    // What a tumbling body shows on average, brighter and darker as it turns; plates flash.
    float faces = 0.30 + 0.35 * pow2(0.5 + 0.5 * dot(pieceX, pieceStar)) + 0.35 * max(dot(pieceZ, pieceStar), 0.0);
    vec3 lit = pieceSun * (pieceBody.z == PIECE_METAL ? METAL * (faces + 5.0 * pow(abs(dot(pieceY, pieceStar)), 24.0))
                                                      : ROCK * faces);
    // A piece smaller than what is drawn covers less of it, and gives as much less light.
    float covers = held * min(pow2(pieceBody.x / R), 1.0);
    // The eye and the film hold on to a glowing streak longer than to a dark one.
    float shown = pow(held, 0.6) * min(pieceBody.x / R, 1.0);
    c += vec4(lit * max(covers, 0.35 * shown) + pieceGlow.xyz * shown, covers) * (1.0 - body);
  }
  c *= pieceGlow.w;
  if (c.a + dot(c.rgb, vec3(1.0)) < 1e-4) discard;
  outColor = applyFogPremult(c, pos);
}
