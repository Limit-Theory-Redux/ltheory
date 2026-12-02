#include fragment
#include math
#include noise
#include draw_block
#include travel_palette

// The travel drive's sheath (vertex/travel_sheath): the hull wrapped in light streaming past it as
// in a wind tunnel. Fine lanes run round the ship's axis, in two layers half a lane apart; down
// each one tiny motes race from the nose to the tail, every lane in its own colour and at its own
// pace, each mote a white-hot point with a fading tail in a shade of its own, tiny sparks
// twinkling between the lanes. The lanes are kept at least a pixel wide (their
// width follows the screen derivative), so they don't crawl or alias however far the ship is. A
// thin film clings to the hull's outline, rippling back along it. As the drive drops out the sheath
// disintegrates: it breaks into grains of its colours that sparkle and thin out to nothing.
// Drawn additively.
//   drawUser[0]: xyz the ship's centre (camera-relative), w its radius
//   drawUser[1]: xyz the ship's forward, w inflate (the vertex stage's)
//   drawUser[2]: xyz the ship's right, w stretch (the vertex stage's)
//   drawUser[3]: x strength (0..1), y seconds (wrapped), z seed, w flash (0..1, the snaps' burst)
//   drawUser[4]: x how far it has disintegrated (0 whole .. 1 gone)

#define center (drawUser[0].xyz)
#define radius (drawUser[0].w)
#define fwd (drawUser[1].xyz)
#define right (drawUser[2].xyz)
#define strength (drawUser[3].x)
#define time (drawUser[3].y)
#define seed (drawUser[3].z)
#define flash (drawUser[3].w)
#define dissolve (drawUser[4].x)

// Lanes round the axis, per layer.
#define LANES 110.0

float hash1(float x) { return fract(sin(x * 127.1 + seed * 31.7) * 43758.5453); }
vec2 hash2(vec2 p) {
  return fract(sin(vec2(dot(p, vec2(127.1, 311.7)), dot(p, vec2(269.5, 183.3))) + seed) * 43758.5453);
}

// One layer of lanes at lane coordinate `a` (lanes round the axis) and `along` (ship radii, +
// toward the nose); `aw` is how many lanes a pixel spans. Its light.
vec3 layer(float a, float along, float aw, float salt) {
  float lane = floor(a) + salt * 1000.0;
  // Each lane's line sits somewhere across it, so the lanes aren't evenly spaced.
  float across = fract(a) - 0.3 - 0.4 * hash1(lane + 0.91);
  float pace = 2.5 + 3.5 * hash1(lane + 0.13);     // radii a second
  float period = 0.35 + 0.8 * hash1(lane + 0.71);  // radii between motes
  float s = (along + time * pace) / period + hash1(lane + 0.37) * 7.0;
  float k = fract(s);
  // The head leads toward the tail (small k), a hot point; the tail trails back toward the nose.
  float tail = 0.25 + 0.4 * hash1(lane + 0.53);
  float body = k < tail ? pow(1.0 - k / tail, 3.0) : 0.0;
  float head = exp(-k * 140.0) + exp(-(1.0 - k) * 500.0);
  // Each mote its own: some lanes' motes missing, each with a brightness and a shade of its own.
  float mote = floor(s);
  float present = step(0.35 + 0.3 * salt, hash1(lane * 1.93 + mote));
  float own = hash1(lane * 0.71 + mote * 1.37);
  // A hairline: a twentieth of a lane, never under a pixel, one drawn wider dimmed to the same light.
  float halfWidth = max(0.02, 0.6 * aw);
  float line = (1.0 - smoothstep(halfWidth * 0.3, halfWidth, abs(across))) * min(1.0, 0.12 / halfWidth);
  float bright = (0.5 + 0.9 * hash1(lane + 0.29)) * (0.4 + 1.2 * own * own);
  vec3 color = travelColor(fract(hash1(lane * 3.17) + 0.08 * (own - 0.5)));
  // The head burns white-hot at its core.
  vec3 light = color * (body * 1.8 + head * 3.0) + vec3(1.6) * head * head * 2.0;
  return light * present * line * bright;
}

// Sparks: tiny points scattered over the sheath between the lanes, each racing back and
// twinkling, a few pixels at most.
vec3 sparks(float a, float along, float aw) {
  vec2 p = vec2(a * 1.5, along * 14.0 + time * 60.0);
  vec2 cell = floor(p);
  vec2 h = hash2(cell + 7.0);
  vec2 dp = (p - (cell + 0.15 + 0.7 * h)) * vec2(1.0, 0.35);
  float size = max(0.05, 0.6 * aw);
  float spark = exp(-dot(dp, dp) / (size * size)) * min(1.0, 0.05 / size);
  float held = step(0.8, h.x);
  float twinkle = 0.5 + 0.5 * sin(time * 50.0 + h.y * 40.0);
  return mix(travelColor(h.y), vec3(1.6), 0.4) * spark * held * twinkle * 2.0;
}

// The grains the sheath breaks into: one per cell over the hull, each going out at its own moment.
vec3 grains(float a, float along, float aw) {
  vec2 p = vec2(a, along * 25.0);
  vec2 cell = floor(p);
  vec2 h = hash2(cell);
  vec2 dp = p - (cell + 0.2 + 0.6 * h);
  // A point a fraction of its cell across, never under a pixel, dimmed when drawn wider.
  float size = max(0.06, 0.5 * aw);
  float grain = exp(-dot(dp, dp) / (size * size)) * min(1.0, 0.06 / size);
  // Only some cells hold one, and each goes out at its own moment.
  float held = step(0.45, h.y);
  float life = smoothstep(h.x, h.x - 0.2, dissolve * 1.2);
  float twinkle = 0.6 + 0.4 * sin(time * 40.0 + h.y * 30.0);
  return travelColor(fract(h.y * 7.3)) * grain * held * life * twinkle * 1.8;
}

void main() {
  vec3 d = pos - center;
  vec3 up = cross(fwd, right);
  float along = dot(d, fwd) / radius;
  float ang = atan(dot(d, up), dot(d, right));
  float a = (ang / TAU + 0.5) * LANES;
  // Lanes a pixel spans (capped at the seam where the angle wraps).
  float aw = min(fwidth(a), 1.0);

  vec3 c = vec3(0.0);
  if (dissolve < 1.0) {
    vec3 lanes = layer(a, along, aw, 0.0) + layer(a + 0.5, along, aw, 1.0) + sparks(a, along, aw);
    c += lanes * (1.0 - smoothstep(0.0, 0.35, dissolve));
  }
  if (dissolve > 0.0) c += grains(a, along, aw);

  // The film on the outline: brighter at grazing angles, rippling back along the hull.
  vec3 N = normalize(normal);
  vec3 V = normalize(-pos);
  float rim = pow(1.0 - abs(dot(N, V)), 3.0);
  float ripple = 0.35 + 0.65 * smoothNoise(vec3(along * 2.5 + time * 6.0, ang * 2.0, seed));
  c += vec3(0.3, 0.55, 1.4) * rim * ripple * 0.25 * (1.0 - dissolve);

  c *= strength * (1.0 + 3.0 * flash);
  outColor = vec4(c, 1.0);
}
