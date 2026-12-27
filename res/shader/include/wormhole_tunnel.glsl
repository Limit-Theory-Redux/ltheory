#ifndef include_wormhole_tunnel
#define include_wormhole_tunnel

/* -- A wormhole seen from inside ---------------------------------------------------
   The tunnel a ship flies through between two systems, worked out along one view ray: gently winding
   walls of glowing gas and starlight drawn out along the way. They wind on out of sight; only once the next
   system is there does the tunnel have an end (`shown`), an opening ahead in which that system lies.
   Lengths are in tunnel radii (the opening's own), directions in the lane's frame: +z from the eye to
   the middle of the opening ahead.

   How far the ship has flown (`s`) only ever grows, and everything on the walls stands at a place
   along the way, so all of it streams past and none comes back. The gas is read from the tiling noise
   volume along a slowly drifting, turning line, so its tiles never line up again.

   Seen from outside, through the way in, the tunnel stands still in its ring: a place along it is told from
   the ring, not from the eye. Its gas churns and turns slowly where it is (`stir`), and the lights on its walls
   are points, which are drawn out into streaks as the ship is taken along (`rush`).

   Nothing on the walls is finer than a pixel sees there: the gas is read as coarsely as the pixel is
   wide, and a streak thinner than a pixel is drawn a pixel wide and as much dimmer.

   The lane's values ride in the draw block's free slots (`drawUser`, filled by `LaneScene`), read by
   `laneNow`. The includer declares `fogNoise` (gen/fog_noise); one that draws the walls also defines
   `LANE_WALLS` and gives `laneOldSky(d)`, the sky the ship left in the direction `d` of the lane's frame.

   Usage: #include wormhole_tunnel (after `fogNoise`)
     laneNow()               the lane
     laneFrame(V)            the unit view direction `V` in the lane's frame
     throughRing(d, m, z)    how far off the middle of a ring (radii) `d` meets its plane: the ring `m` aside
                             and `z` ahead; < 1 through it, huge away from it
     laneMouth(d, w)         how far off the middle of the way in, 1 at the edge it stands open to
     laneDepth(d, w)         how far from the eye the tunnel is drawn
     tunnelLight(d, w, px)   HDR light of the walls along `d`; px a pixel's angle
     tunnelClear(d, w, torn) what the gas in the tunnel's bends leaves of the opening's light, and of the mist's
     farMist(w, u, n)        the light of the mist in the opening, `u` from its middle toward `n`
     farStar(d, w)           the next system's star in it: rgb its disc, and its glow in the mist
----------------------------------------------------------------------------------- */

#include math
#include lattice_noise
#include draw_block

struct Lane {
  float s;       // how far the ship has flown (tunnel radii)
  float ahead;   // how far ahead the opening is (<= 0: the eye is through it)
  vec2 aside;    // its middle, from the eye across the way
  vec2 off;      // the eye, from the tunnel's middle
  float shell;   // how far from the eye the tunnel is drawn (world units), before what lies behind it: while the way in
                 // is ahead, how far off its plane is
  bool cut;      // the opening is a hole: the next system shows through it
  float mist;    // how much of the mist is left in the opening (1..0)
  float width;   // how wide the way in stands open (0..1 of its ring)
  vec3 star;     // the next system's star: its light's colour, as far as the end is in sight
  float starAng; // its angular radius (radians)
  vec3 toStar;   // the way to it (unit)
  float glow;    // how much of its glow in the mist is left (1..0); of the old sky's light on the walls until it shows
  float mouth;   // how far ahead the way in is (> 0: the eye has not passed it yet; the tunnel shows only through it)
  vec2 mouthAside; // its middle, from the eye across the way
  float fixedAt; // the place along the way the gas in the opening is told by: the way in's while it is ahead
  float rush;    // how far the ship is taken along (0..1)
  float stir;    // the seconds the gas has churned
  float shown;   // how far the tunnel's end is in sight (0: it winds on, 1)
};

Lane laneNow() {
  Lane w;
  w.s = drawUser[0].x;
  w.ahead = drawUser[0].y;
  w.aside = drawUser[0].zw;
  w.off = vec2(drawUser[1].w, drawUser[2].w);
  w.shell = abs(drawUser[3].w);
  w.cut = drawUser[3].w < 0.0;
  w.mist = drawUser[6].x > 0.0 ? 1.0 : drawUser[4].w;
  w.width = drawUser[6].x > 0.0 ? drawUser[4].w : 1.0;
  w.star = drawUser[5].xyz;
  w.starAng = drawUser[5].w;
  w.mouth = drawUser[6].x;
  w.mouthAside = drawUser[6].yz;
  w.glow = drawUser[6].w;
  w.fixedAt = w.s + max(w.mouth, 0.0);
  w.shown = drawUser[4].x;
  w.rush = drawUser[4].y;
  w.stir = drawUser[4].z;
  // While the way in is ahead the star is in the middle of the opening; after it, where it is said to be.
  w.toStar = normalize(w.mouth > 0.0 ? vec3(w.aside, max(w.ahead, 1e-3)) : vec3(drawUser[6].yz, 1.0));
  return w;
}

vec3 laneFrame(vec3 V) {
  vec3 z = normalize(drawUser[1].xyz);
  vec3 x = normalize(cross(drawUser[2].xyz, z));
  return vec3(dot(V, x), dot(V, cross(z, x)), dot(V, z));
}

float throughRing(vec3 d, vec2 middle, float ahead) {
  if (d.z <= 1e-4 || ahead <= 0.0) return 1e6;
  return length(d.xy * (ahead / d.z) - middle);
}

// How far from the eye the tunnel is drawn along `d`.
float laneDepth(vec3 d, Lane w) {
  return w.mouth > 0.0 ? w.shell / max(d.z, 1e-3) : w.shell;
}

// How rough the edge of the way in is (0 a gate's ring holds it, 1 only a ship's own drive), in a slot of the draw
// block's normal matrix, which nothing here has use for.
float laneRough() { return mWorldIT[0].x; }

// How far its light is blue and white instead of blue, violet and rose (0..1), in the slot after it.
float lanePale() { return mWorldIT[0].y; }

// How far off the middle of the way in `d` is, 1 at the edge it stands open to: uneven while it opens, and where no
// ring holds it round: its edge is torn by light/wormhole_opening then, which sees what lies on both sides of it.
float laneMouth(vec3 d, Lane w) {
  float e = throughRing(d, w.mouthAside, w.mouth);
  if (e > 1.5) return 1e6;
  vec2 n = d.xy * (w.mouth / d.z) - w.mouthAside;
  float torn = textureLod(fogNoise, vec3(n * 0.3, 0.09 * w.stir), 0.0).x - 0.5;
  float opening = 4.0 * w.width * (1.0 - w.width) * (1.0 - laneRough());
  return e / max(w.width * (1.0 + 0.7 * torn * opening), 1e-3);
}

const float kWallReach = 60.0;
const int kWallSteps = 18;

// Where the tunnel's middle runs, `s` along the way: it winds, and never the same way twice.
vec2 tunnelWinds(float s) {
  return vec2(0.62 * sin(0.1130 * s) + 0.95 * sin(0.0517 * s + 1.3),
              0.55 * sin(0.0970 * s + 2.1) + 0.90 * sin(0.0431 * s));
}

// The tunnel's middle `z` ahead of the eye, seen from it: from the way in, or from the eye once that is behind it,
// through the middle of the opening ahead.
vec2 tunnelMiddle(Lane w, float z) {
  float from = max(w.mouth, 0.0);
  vec2 here = tunnelWinds(w.fixedAt) + w.off;
  if (z <= from) return tunnelWinds(w.s + z) - here;
  return tunnelWinds(w.s + z)
      - mix(here, tunnelWinds(w.s + w.ahead) - w.aside, min((z - from) / max(w.ahead - from, 1e-3), 1.0));
}

// How far outside wall `k` (0..2, one round the other) the ray along `d` is after `t`: < 0 inside it.
float wallMiss(vec3 d, Lane w, float t, int k) {
  float z = d.z * t;
  // The walls draw together at the opening, once there is one.
  float open = 1.0 - w.shown * exp(-0.35 * max(w.ahead - z, 0.0));
  float radius = 1.0 + (k == 0 ? -0.18 : k == 1 ? 0.22 : 0.80) * open;
  return length(d.xy * t - tunnelMiddle(w, z)) - radius;
}

// What the gas in the tunnel's bends leaves of the light along `d` (1..0), the thicker the longer the way through it.
// x: of the opening's. y: of the glow the mist before it has, which is brightest near the opening: only what lies
// before the walls shows. `torn` 0..1: how thick the gas is there, 0.5 on the whole. `LaneScene:starSeen` works out x
// for what is drawn over the scene.
const int kClearSteps = 12;
const float kGasDepth = 0.45; // optical depth of a tunnel radius of the walls' gas
const float kDirectDepth = 3.0; // so much deeper it is for the star's own light: what is scattered out of that glows on

vec2 tunnelClear(vec3 d, Lane w, float torn) {
  // From the way in on: before it there are no walls.
  float from = max(w.mouth, 0.0);
  float way = w.ahead - from;
  if (way <= 0.0) return vec2(1.0);
  if (d.z <= 1e-4) return vec2(0.0);
  float dz = way / float(kClearSteps), gas = 0.0, glow = 0.0;
  for (int i = 0; i < kClearSteps; i++) {
    float f = (float(i) + 0.5) / float(kClearSteps);
    float z = from + f * way;
    float inner = 1.0 - 0.18 * (1.0 - exp(-0.35 * (w.ahead - z)));
    gas += dz * kGasDepth * (0.5 + torn) * smoothstep(0.0, 0.35, length(d.xy * (z / d.z) - tunnelMiddle(w, z)) - inner);
    glow += 2.0 * f * exp(-gas);
  }
  return vec2(exp(-gas), glow / float(kClearSteps));
}

vec4 tunnelNoise(vec3 q, float foot) {
  return textureLod(fogNoise, q * 0.125, log2(max(foot * 16.0, 1.0)));
}

// Light drawn out along the wall: `n` streaks round it, each a while long, at the angle `a` (turns) and
// `s` along the way. `drawn`: how far each is drawn out (0..1), a point at 0. `footA`, `footS`: a pixel's size there.
vec3 drawnStars(float a, float s, float n, float len, float drawn, float footA, float footS, int salt) {
  float lane = a * n;
  int i = int(floor(lane));
  float across = fract(lane) - 0.5;
  // Each streak's row starts somewhere else.
  float row = s / len + latticeValue(ivec3(i, 3, 0), uint(salt)) * 7.0;
  int j = int(floor(row));
  float pick = latticeValue(ivec3(i, j, 1), uint(salt));
  if (pick > 0.26) return vec3(0.0);
  float bright = latticeValue(ivec3(i, j, 2), uint(salt));
  float at = 0.3 * (latticeValue(ivec3(i, j, 4), uint(salt)) - 0.5);
  float width = 0.012 + 0.022 * bright;
  float shown = max(width, 0.75 * footA * n);
  // A lane narrower than a pixel or two shows no streaks, only their mean, which the haze stands for.
  float seen = 1.0 - smoothstep(0.25, 0.6, footA * n);
  float x = (across - at) / shown;
  float half_ = 0.5 * max(drawn, clamp(max(6.0 * width * TAU / n, 2.0 * footS) / len, 0.0, 1.0));
  float soft = clamp(footS / len, 0.4, 0.5);
  float along = 1.0 - smoothstep(1.0 - 2.0 * soft, 1.0, abs(fract(row) - 0.5) / half_);
  float warm = smoothstep(0.55, 1.0, latticeValue(ivec3(i, j, 5), uint(salt)));
  vec3 tint = mix(vec3(0.55, 0.72, 1.35), vec3(1.25, 0.95, 0.85), warm);
  return tint * (exp(-x * x) * along * seen * (width / shown) * (0.10 + 0.75 * bright * bright * bright));
}

// How much of the next star's light falls on the wall `z` ahead: it shines in through the opening.
float starShine(Lane w, float z) {
  float r = max(w.ahead - z, 0.0);
  return 0.30 / (1.0 + 0.10 * r * r);
}

#ifdef LANE_WALLS
vec3 tunnelLight(vec3 d, Lane w, float px) {
  // From the way in on: before it there are no walls.
  float from = max(w.mouth, 0.0) / max(d.z, 1e-4);
  // They end at the opening once it shows.
  float end = min((max(w.ahead, 0.0) - max(w.mouth, 0.0)) / max(d.z, 1e-4), kWallReach);
  float reach = d.z > 0.0 ? from + mix(kWallReach, end, w.shown) : kWallReach;
  // The ray meets three walls, one round the other: the first two are torn veils. Found in growing
  // steps, then closed in on.
  float t0 = max(from, 0.12);
  float grow = pow(max(reach, t0 + 0.08) / t0, 1.0 / float(kWallSteps));
  vec3 hit = vec3(reach);
  float t = t0;
  float was = wallMiss(d, w, t0, 0);
  int k = 0;
  for (int i = 0; i < kWallSteps + 3; i++) {
    if (k > 2 || t >= reach) break;
    float next = min(t * grow, reach);
    float now = wallMiss(d, w, next, k);
    if (now < 0.0) {
      t = next;
      was = now;
      continue;
    }
    // Crossed between the two: close in, then look for the next wall from here.
    float a = t, b = next, fa = was, fb = now;
    for (int n = 0; n < 2; n++) {
      float c = mix(a, b, clamp(fa / min(fa - fb, -1e-6), 0.02, 0.98));
      float fc = wallMiss(d, w, c, k);
      if (fc < 0.0) { a = c; fa = fc; } else { b = c; fb = fc; }
    }
    t = mix(a, b, clamp(fa / min(fa - fb, -1e-6), 0.0, 1.0));
    if (k == 0) hit.x = t; else if (k == 1) hit.y = t; else hit.z = t;
    k++;
    was = wallMiss(d, w, t, min(k, 2));
  }

  float sine = max(length(d.xy), 0.02);
  vec3 sum = vec3(0.0);
  float through = 1.0;
  for (int j = 0; j < 3; j++) {
    float tk = j == 0 ? hit.x : j == 1 ? hit.y : hit.z;
    float z = d.z * tk, s = w.s + z, fk = float(j);
    vec2 out_ = d.xy * tk - tunnelMiddle(w, z);
    float r = max(length(out_), 1e-3);
    vec2 n = out_ / r;
    // The walls turn slowly along the way.
    float turn = (0.045 * s + 0.02 * w.stir) * (1.0 - 0.3 * fk) + fk * 2.1;
    float cs = cos(turn), sn = sin(turn);
    vec2 m = vec2(n.x * cs - n.y * sn, n.x * sn + n.y * cs);
    float footA = px * tk / r, footS = px * tk / sine;
    vec3 drift = vec3(0.021 * s + 3.7 * fk, 0.0137 * s, 5.3 * fk);
    float foot = max(footA * 1.7, footS * 0.27);
    // The two go different ways through the noise, so the gas changes its shape where it is.
    vec4 broad = tunnelNoise(vec3(m * 0.85, s * 0.17) + drift + w.stir * vec3(0.031, -0.022, 0.0), foot * 0.8);
    vec4 fine = tunnelNoise(vec3(m * (1.7 + 0.5 * fk), s * 0.27) + drift.zxy + (broad.xyw - 0.5) * 2.2
        + w.stir * vec3(-0.043, 0.052, 0.0), foot);
    float body = smoothstep(0.36, 0.74, 0.62 * broad.x + 0.38 * fine.x);
    float thread = smoothstep(0.42, 0.95, fine.y);
    float dens = body * (0.35 + 0.65 * fine.w) + 0.75 * thread * thread * (0.25 + body);
    // Blue to violet, a rose here and there; the next star's light on it the nearer the opening.
    vec3 cool = mix(vec3(0.07, 0.17, 0.62), vec3(0.32, 0.13, 0.66), smoothstep(0.38, 0.66, broad.w));
    cool = mix(cool, vec3(0.62, 0.16, 0.42), 0.7 * smoothstep(0.60, 0.78, broad.y));
    vec3 hot = mix(vec3(0.45, 0.62, 1.25), vec3(1.0, 0.62, 1.1), smoothstep(0.42, 0.7, broad.w));
    cool = mix(cool, vec3(0.06, 0.18, 0.58) * (0.6 + 0.7 * broad.w), lanePale());
    hot = mix(hot, vec3(0.66, 0.88, 1.25), lanePale());
    vec3 own = cool * dens + hot * thread * thread * 0.55 * body;
    vec3 lit = w.star * starShine(w, z) * (0.12 + dens);
    // The gas close by thins out: no wall stands before the eye.
    float near = smoothstep(0.35, 1.6, tk);
    float cover = clamp(dens * (j == 0 ? 0.55 : j == 1 ? 0.75 : 1.2), 0.0, 1.0) * near;
    float haze = exp(-tk / 24.0);
    float turns = atan(m.y, m.x) / TAU + 0.5;
    float across = j == 0 ? 34.0 : j == 1 ? 58.0 : 90.0;
    vec3 streaks = drawnStars(turns, s, across, j == 0 ? 3.2 : 4.6, w.rush, footA / TAU, footS,
        11 + 7 * j);
    streaks = mix(streaks, vec3(0.70, 0.90, 1.25) * dot(streaks, vec3(0.33)), lanePale());
    vec3 gas = own * (j == 2 ? 0.8 : 1.0) + lit * (0.2 + 0.8 * cover);
    sum += through * haze * near * (gas + streaks * (1.0 - 0.6 * cover));
    through *= 1.0 - cover;
    if (j == 2) {
      // Behind the veils the sky the ship left, drawn out along the wall, until the next system's takes its place.
      vec3 old = laneOldSky(normalize(vec3(n, 0.35)));
      old = mix(old, vec3(0.45, 0.80, 1.80) * dot(old, vec3(0.2126, 0.7152, 0.0722)), lanePale());
      if (!w.cut) sum += through * haze * old * (0.5 * w.glow);
      // Far off all of it runs together.
      float far = 1.0 - exp(-hit.x / 24.0);
      vec3 mist = vec3(0.055, 0.075, 0.21) + w.star * 0.10 * starShine(w, max(z, 0.0)) * step(0.0, d.z);
      sum += far * mist;
    }
  }
  return sum;
}
#endif

vec3 farMist(Lane w, float u, vec2 n) {
  float turn = 0.03 * w.fixedAt + 0.02 * w.stir + 1.2 * u;
  vec2 m = vec2(n.x * cos(turn) - n.y * sin(turn), n.x * sin(turn) + n.y * cos(turn)) * u;
  vec4 a = tunnelNoise(vec3(m * 0.9, w.fixedAt * 0.03 + w.stir * 0.03), 0.02 * max(w.ahead, 1.0));
  float body = smoothstep(0.3, 0.75, a.x);
  // Dark lanes and lit folds, as the walls have, bluer toward them.
  float folds = smoothstep(0.35, 0.8, a.y) * body;
  vec3 gas = mix(vec3(0.05, 0.06, 0.15), vec3(0.16, 0.13, 0.34), smoothstep(0.2, 1.1, u));
  // The star lights it, by far the most right round it.
  float shine = 0.45 * exp(-1.6 * u) + 0.10 / (0.05 + u * u);
  return gas * (0.35 + body + 1.2 * folds) + w.star * (0.05 + 0.25 * body + 0.35 * folds) * shine;
}

// x: how much of the star's disc is there, y: its glow in the mist.
vec2 farStar(vec3 d, Lane w) {
  float off = length(d - w.toStar);
  float a = off / max(w.starAng, 1e-4);
  float disc = 1.0 - smoothstep(0.85, 1.15, a);
  return vec2(disc, 0.55 / (1.0 + 0.10 * a * a) + 0.12 * exp(-2.0 * off * max(w.ahead, 1.0)));
}

#endif
