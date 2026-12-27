#ifndef include_lava_field
#define include_lava_field

#include noise
#include planet_detail
#include volcano

/* -- Lava fields -----------------------------------------------------------------
   Where a lava world's lava is: the fissures of its volcanic provinces and the cracks
   beside them, its calderas' lakes, its volcanoes' calderas and flows, and the seas on
   its low ground. The height function lays its ground by it (include/planet_height:
   lakes level, fissures sunk and smooth), the bake writes the signed distance to it into
   the surface map, and the material, close up, evaluates the same field again at each
   pixel, finer than the map's texels.
---------------------------------------------------------------------------------- */

// The seed's own place in the noise (`seed` 0..1).
vec3 lavaSeedOffset(float seed) {
  return 61.0 * noise3(seed * 91.71 + 3.1) + vec3(7.0, 13.0, 29.0);
}

// Gradient noise at `p` with its gradient.
vec4 lavaNoiseD(vec3 p, uint salt) {
  return gradNoiseDAt(floor(p), fract(p), salt);
}

// The noise at `(p + warp) * freq + so` with its gradient, and its value alone: precise however large `so` is, where
// a float's sum would hold a place on an Earth to some ten metres only.
vec4 lavaNoiseD(PlanetPoint p, vec3 warp, float freq, vec3 so, uint salt) {
  vec3 cell, place;
  planetLatticeAt(p, freq, so, freq * warp, cell, place);
  return gradNoiseDAt(cell, place, salt);
}

float lavaNoise(PlanetPoint p, vec3 warp, float freq, vec3 so, uint salt) {
  vec3 cell, place;
  planetLatticeAt(p, freq, so, freq * warp, cell, place);
  return gradNoiseAt(cell, place, salt);
}

// The scales of a lava crust's plates: from ~150 km across (42 cycles a radian on an Earth), each a quarter of
// the last; how high its plates stand at most (radians: ~1 m); and how fast it drifts (radians a second: ~0.5 m).
const int kLavaCrustScales = 8;
const float kLavaPlateHigh = 1.5e-7;
const float kLavaDrift = 8e-8;

// How deep lava lies for each metre from its shore.
const float kLavaShoreSlope = 0.03;

// How far off the lava a shut crack keeps: past its heat (radians).
const float kLavaShut = 0.06;

// The signed distance to the lava in the cracks along a noise's zero lines (`n` the noise and its gradient, `freq` its
// cycles a radian), which wind and never meet at the corners of a grid; `width` their half-width there (0 shut).
float lavaCrack(vec4 n, float freq, float width) {
  float off = abs(n.x) / (freq * max(length(n.yzw), 0.35));
  return off - width + kLavaShut * (1.0 - smoothstep(0.0, 0.001, width));
}

// The radius (radians) of the caldera in the summit of the `i`-th volcano, a cone of radius `cone`, toward `l`
// (`volcanoLocal`): its walls slumped in bays.
float volcanoCalderaRadius(vec2 l, float cone, int i) {
  return 0.16 * cone * (0.8 + 0.4 * smoothNoise(vec3(l * 9.0 / cone, float(i))));
}

// The active volcanoes' cones round the direction `hi + lo` (its parts kept apart for precision,
// `volcanoLocal`): x the height they add (shields, a caldera sunk in each summit), y the signed distance
// (radians) to their lava: the caldera's lake and the flows down their flanks, each winding its own way and
// thinning toward its end.
vec2 volcanoField(vec3 hi, vec3 lo, float seed, float volcanoes) {
  vec3 p = hi + lo;
  vec2 o = vec2(0.0, 1e30);
  int n = volcanoCount(volcanoes);
  for (int i = 0; i < kVolcanoes; ++i) {
    if (i >= n) break;
    vec4 v = volcanoAt(i, seed);
    if (dot(p, v.xyz) < 0.9) continue;
    vec2 l = volcanoLocal(hi, lo, v.xyz);
    float d = length(l);
    float x = d / v.w;
    if (x > 2.5) continue;
    // A shield: broad and low, steeper near its summit, its caldera a step down within it.
    float cone = pow(saturate(1.0 - x / 2.5), 2.2) * 0.22 - 0.05 * (1.0 - smoothstep(0.12, 0.2, x));
    o.x += cone;
    float caldera = d - volcanoCalderaRadius(l, v.w, i);
    float a = atan(l.y, l.x);
    for (int k = 0; k < 5; ++k) {
      float salt = float(i) * 7.0 + float(k);
      float dir = 6.2832 * noise(vec4(v.xyz, salt + seed));
      float reach = v.w * (1.2 + 1.6 * noise(vec4(v.xyz, salt + seed + 3.1)));
      // Winding downhill: its heading drifts with the distance.
      float heading = dir + 0.5 * (smoothNoise(vec3(d * 28.0, salt, seed * 10.0)) - 0.5)
                    + 0.14 * (smoothNoise(vec3(d * 150.0, salt + 3.0, seed * 10.0)) - 0.5);
      float off = a - heading;
      off = atan(sin(off), cos(off));
      if (abs(off) > 1.2) continue;
      float across = d * sin(abs(off));
      float width = 0.003 * saturate(1.0 - d / reach) * (0.6 + 0.6 * noise(vec4(v.xyz, salt + 9.0)));
      caldera = min(caldera, across - width);
    }
    // (Past its foot none is near.)
    o.y = min(o.y, caldera + kLavaShut * smoothstep(1.7, 2.5, x));
  }
  return o;
}

// Where the molten lava lies round a point: signed distances (radians over the surface), below 0 within it.
struct LavaPlace {
  float flow;      // to its fissures, the cracks beside them and its volcanoes' flows, which run over the ground
  float pool;      // to the nearest caldera's lake, which lies level
  vec3 centre;     // that caldera's middle (a direction)
  float radius;    // how far its walls stand from there (radians; 0 for a volcano's, sunk in its own summit)
  float activity;  // how active the country is, 0..1
  float level;     // the lake's level (`h`; `planetLava`, include/planet_height, finds it)
};

// No lava near. (Metal cannot hold a struct with a vector in it as a constant.)
LavaPlace noLava() {
  return LavaPlace(1.0, 1.0, vec3(0.0, 1.0, 0.0), 0.0, 0.0, 0.0);
}

// The distance to the nearest active volcano's caldera (`volcanoField`'s), and that volcano's summit.
float volcanoCaldera(PlanetPoint p, float seed, float volcanoes, out vec3 summit) {
  float sd = 1.0;
  summit = vec3(0.0, 1.0, 0.0);
  int n = volcanoCount(volcanoes);
  for (int i = 0; i < kVolcanoes; ++i) {
    if (i >= n) break;
    vec4 v = volcanoAt(i, seed);
    if (dot(p.hi + p.lo, v.xyz) < 0.99) continue;
    vec2 l = volcanoLocal(p.hi, p.lo, v.xyz);
    float d = length(l) - volcanoCalderaRadius(l, v.w, i);
    if (d < sd) { sd = d; summit = v.xyz; }
  }
  return sd;
}

// The lattice of a lava world's calderas (cells a radian), one a cell at most.
const float kLavaCalderas = 6.5;

// The caldera of the lattice cell `c`, by its hashes `own` and `inside` (its middle in the cell): its radius (cells),
// and whether it erupts: only one whose middle lies on the ground, so its lake is a wide one.
float lavaCaldera(vec3 c, vec3 own, vec3 inside, vec3 so, out bool erupts) {
  float radius = 0.05 + 0.15 * own.y * own.y * own.y;
  erupts = own.x < 0.2 && abs(length(c + inside - so) - kLavaCalderas) < 0.08;
  return erupts ? max(radius, 0.085 + 0.06 * own.y) : radius;
}

// The nearest of its erupting calderas to `p` (unit): x how far off its lake lies (radians; 1 for none near), y how
// strongly it erupts (0..1).
vec2 lavaEruption(vec3 p, vec3 so) {
  vec2 o = vec2(1.0, 0.0);
  vec3 at = p * kLavaCalderas + so;
  vec3 first = floor(at - 0.5);
  for (int i = 0; i < 8; ++i) {
    vec3 c = first + vec3(float(i & 1), float((i >> 1) & 1), float(i >> 2));
    vec3 own = cellHash(c, 5112u);
    if (own.x >= 0.2) continue;
    vec3 inside = 0.35 + 0.3 * cellHash(c, 5111u);
    bool erupts;
    float radius = lavaCaldera(c, own, inside, so, erupts);
    float off = max(length(at - c - inside) - radius, 0.0) / kLavaCalderas;
    if (erupts && off < o.x) o = vec2(off, own.z);
  }
  return o;
}

// The lava round `p` (unit) but for its seas. Volcanic provinces lie between old, quiet crust, more of them the more
// of the lava shows (`lava`, 0..1). In them fissures open, jagged, and taper out; smaller ones branch off to one side
// of each, and smaller ones yet off those. Elsewhere the crust pulled apart in thin arcs side by side.
// Calderas a few tens to a few hundred kilometres wide (on an Earth) hold lakes, as Io's paterae do.
LavaPlace lavaPlace(PlanetPoint p, vec3 so, float lava, float seed, float volcanoes) {
  LavaPlace o = noLava();
  vec3 none = vec3(0.0);
  // How far off its place the lava's noises are read, so nothing runs straight.
  vec3 w = 0.05 * lavaNoiseD(p, none, 2.9, so, 5101u).yzw;
  w += 0.013 * lavaNoiseD(p, none, 11.0, so, 5102u).yzw;
  w += 0.0045 * lavaNoiseD(p, none, 43.0, so, 5103u).yzw;
  w += 0.0014 * lavaNoiseD(p, none, 150.0, so, 5115u).yzw;
  float province = lavaNoise(p, none, 1.5, so, 5104u) + 0.6 * lavaNoise(p, w, 3.7, so, 5105u);
  o.activity = smoothstep(-0.05, 0.5, province + 1.1 * (lava - 0.42));

  // Fissures, each open along some of its length; those that branch off it; and those off these.
  float ragged = lavaNoise(p, w, 17.0, so, 5108u);
  float open = smoothstep(0.1, 0.55, 0.8 * o.activity - 0.25 + 0.8 * lavaNoise(p, w, 5.3, so, 5107u));
  vec4 n = lavaNoiseD(p, w, 3.1, so, 5106u);
  float off = abs(n.x) / (3.1 * max(length(n.yzw), 0.35));
  o.flow = lavaCrack(n, 3.1, 0.0026 * open * (0.7 + 0.6 * ragged));
  float reach = open * exp(-off / 0.07) * smoothstep(0.0, 0.04, n.x);
  if (reach > 0.02) {
    vec4 b = lavaNoiseD(p, w, 10.0, so, 5109u);
    o.flow = min(o.flow, lavaCrack(b, 10.0, 0.0019 * smoothstep(0.12, 0.8, reach) * (0.7 + 0.8 * ragged)));
    float beside = abs(b.x) / (10.0 * max(length(b.yzw), 0.35));
    float small = reach * exp(-beside / 0.022) * smoothstep(0.0, 0.05, b.x);
    if (small > 0.02) {
      o.flow = min(o.flow, lavaCrack(lavaNoiseD(p, w, 29.0, so, 5110u), 29.0,
                                     0.0011 * smoothstep(0.08, 0.6, small) * (0.6 + 1.2 * ragged)));
    }
  }
  // Arcs: the crust's pull drew them side by side, along the level lines of a broad field.
  float pull = smoothstep(0.12, 0.4, lavaNoise(p, w, 2.4, so, 5116u) + 0.35 * (o.activity - 0.6));
  if (pull > 0.0) {
    vec4 field = lavaNoiseD(p, 0.4 * w, 1.7, so, 5117u);
    const float kApart = 0.085;
    float line = field.x / kApart;
    float nearest = floor(line + 0.5);
    // Each arc opens along its own stretches.
    float along = lavaNoise(p, w + 0.7 * cellHash(vec3(nearest, 0.0, 0.0), 5118u), 6.5, so, 5119u);
    float width = 0.0012 * pull * smoothstep(0.0, 0.35, along) * (0.8 + 0.8 * ragged);
    // (Halfway to the next, no arc is near.)
    float shut = kLavaShut * smoothstep(0.25, 0.5, abs(line - nearest));
    o.flow = min(o.flow, lavaCrack(vec4((line - nearest) * kApart, field.yzw), 1.7, width) + shut);
  }

  // Calderas: one a cell at most, near its middle, so the eight cells round a point hold every one near it. Their
  // walls slumped in bays.
  vec3 whole, place;
  planetLattice(p, kLavaCalderas, so, whole, place);
  vec3 first = floor(place - 0.5);
  float walls = 1.0 + 0.28 * lavaNoise(p, w, 21.0, so, 5113u) + 0.1 * lavaNoise(p, w, 70.0, so, 5114u);
  for (int i = 0; i < 8; ++i) {
    vec3 off = first + vec3(float(i & 1), float((i >> 1) & 1), float(i >> 2));
    vec3 c = whole + off;
    vec3 own = cellHash(c, 5112u), inside = 0.35 + 0.3 * cellHash(c, 5111u);
    bool erupts;
    float radius = lavaCaldera(c, own, inside, so, erupts);
    if (!erupts && own.x > 0.1 + 0.7 * o.activity) continue;
    float d = length(place - off - inside);
    if (d > 0.6) continue;
    float sd = (d - radius * walls) / kLavaCalderas + kLavaShut * smoothstep(0.3, 0.5, d);
    if (sd < o.pool) {
      o.pool = sd;
      o.centre = normalize(c + inside - so);
      o.radius = radius / kLavaCalderas;
    }
  }

  if (volcanoes > 0.0) {
    vec3 summit;
    float sd = volcanoCaldera(p, seed, volcanoes, summit);
    if (sd < o.pool) { o.pool = sd; o.centre = summit; o.radius = 0.0; }
    o.flow = min(o.flow, volcanoField(p.hi, p.lo, seed, volcanoes).y);
  }
  return o;
}

// The distance to a lava sea's shore where the ground stands `h` high (its level 0.5), as its shores slope.
float lavaSea(float h) {
  return (h - 0.5) * 0.45;
}

// The borders of a crust's plates over a surface facing `up` at the place `at` in the lattice cell `cell`, each plate
// the ground nearest one lattice cell's own point: x how far off (cells) the nearest lies, y the plate's own number
// (0..1), z how far into the plate the place surely lies (cells), without a step anywhere; `across` the way over the
// surface from one plate to the other. The points keep off their cells' sides, so the eight cells round a place hold
// the plates that meet near it.
vec3 lavaPlateBorder(vec3 cell, vec3 at, vec3 up, uint salt, out vec3 across) {
  vec3 first = floor(at - 0.5);
  float d1 = 1e30, d2 = 1e30, own = 0.0;
  vec3 m1 = vec3(0.0), m2 = vec3(1.0);
  for (int i = 0; i < 8; ++i) {
    vec3 c = first + vec3(float(i & 1), float((i >> 1) & 1), float(i >> 2));
    vec3 r = cellHash(cell + c, salt);
    vec3 middle = c + 0.12 + 0.76 * r;
    vec3 to = at - middle;
    float d = dot(to, to);
    if (d < d1) {
      d2 = d1; m2 = m1;
      d1 = d; m1 = middle;
      own = r.x;
    } else if (d < d2) {
      d2 = d; m2 = middle;
    }
  }
  // Two points far apart in depth meet in a border nearly level with the surface: along it, that lies farther off.
  vec3 between = m2 - m1;
  float apart = dot(between, between), deep = dot(between, up);
  across = normalize(between - deep * up + 1e-6 * m1);
  float off = (d2 - d1) / (2.0 * sqrt(max(apart - deep * deep, 0.02 * apart)));
  // A point beyond the eight cells lies at least 0.62 cells away.
  return vec3(off, own, min(off, max(0.0, 0.6 * (0.62 * 0.62 - d1))));
}

// How a glowing surface's light falls with its temperature (a power of its share of the hottest's): the light one sees
// of a black body at these temperatures, not its heat (Wien's law at 0.6 um: a power of ~11 at 2200 K, ~16 at 1500 K).
const float kLavaFade = 9.0;
// And the lava whose light is drawn at full strength (K): cooler lava is dimmer, all of it.
const float kLavaBright = 2200.0;

// The light of open lava as a pixel sees it: `share` of the pixel, at `hot` of the hottest lava's temperature.
struct LavaLight {
  float share, hot;
};

float lavaBrightness(LavaLight l) {
  return l.share * pow(l.hot, kLavaFade);
}

LavaLight lavaBrighter(LavaLight a, LavaLight b) {
  if (lavaBrightness(b) > lavaBrightness(a)) return b;
  return a;
}

// The skin over fresh lava by one scale's plates (`border`, lavaPlateBorder's), 0..1: none along their edges, each
// plate as cool as its own age.
float lavaSkin(vec3 border) {
  return smoothstep(0.0, 0.12, border.z) * mix(0.35, 1.0, border.y);
}

// The seam `off` cells away between two of a scale's plates, seen by a pixel `foot` cells wide: how far it stands open
// and how hot it is where `open` is high (0..1; it changes over many plates, so a seam keeps its width along its
// length). `pixel` is the pixel's width across the seam (cells): a thinner one takes its share of it. Lava wells up
// along its middle and skins over as it spreads (`skin`), so one wide enough to look into is hottest there. `glow` is
// the scale's own brightness.
LavaLight lavaSeam(float off, float foot, float pixel, float open, float glow, float skin) {
  float wide = 0.006 + 0.018 * open * open;
  float into = wide - off;
  float middle = saturate(into / wide);
  float hot = mix(0.9, (1.0 - 0.3 * pow(1.0 - middle, 1.5)) * (1.0 - 0.35 * skin * (1.0 - 0.35 * middle)),
                  smoothstep(1.0, 4.0, wide / foot));
  // A dimmer seam is a cooler one.
  hot *= pow(max(glow * mix(0.45, 1.0, open), 1e-4), 1.0 / kLavaFade);
  return LavaLight(saturate((min(wide, off + 0.5 * pixel) - max(-wide, off - 0.5 * pixel)) / pixel), hot);
}

// How old lava flows darken or pale a crust at `p` (unit), about -1..1, seen at the footprint `foot` (radians): lobes
// over lobes, each flow of its own age and even within its edges.
float lavaFlowAge(vec3 p, vec3 so, float foot) {
  vec3 w = p + 0.02 * lavaNoiseD(p * 7.0 + so, 5120u).yzw;
  if (foot < 0.015) w += 0.005 * lavaNoiseD(p * 31.0 + so, 5121u).yzw;
  float age = 0.35 * gradNoise(w * 2.1 + so, 5145u);
  float amp = 0.8, freq = 3.2;
  for (int i = 0; i < 4; ++i) {
    float fade = detailFade(foot, 1.5 * freq);
    if (fade <= 0.0) break;
    float n = 1.5 * gradNoise(w * freq + so, 5130u + uint(i)) + 20.4;
    float flow = floor(n);
    float t = mix(cellHash(vec3(flow, float(i), 0.0), 5140u).x, cellHash(vec3(flow + 1.0, float(i), 0.0), 5140u).x,
                  smoothstep(0.72, 1.0, n - flow));
    age += fade * amp * (t - 0.5);
    amp *= 0.62;
    freq *= 2.9;
  }
  return age;
}

#endif
