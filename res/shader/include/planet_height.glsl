#ifndef include_planet_height
#define include_planet_height

#include math
#include noise
#include planet_detail
#include lava_field

/* -- A planet's height ------------------------------------------------------------
   One height function for a terrain planet's surface, evaluated at any point of the
   unit sphere and any footprint, so every distance shows the same planet:
     - gen/planet bakes it into the surface's cube map, with no detail (the far body);
     - material/planet adds its detail where a texel of that map spans several pixels;
     - gen/planet_height evaluates it over a patch of a cube face, for the CPU
       (`PlanetHeight`: colliders, landing) and, later, the terrain's patches.

   Height `h`: 0.5 is the sea's level, 1 the highest land, 0 the deepest sea floor
   (the bake's x channel). Over the surface it stands `(h - 0.5) * scale` planet radii
   above the sea, `scale` the shading's relief (`PlanetHeight.scale`).

   The terrain (`planetTerrain`) is the bake's: continents, plate-boundary mountains,
   maria and craters at two scales, plus the volcanoes. Its detail (`planetDetail`)
   carries the mountains' crests and the craters further down in scale, each octave
   fading out as its wavelength nears the footprint (`detailFade`), so it never
   aliases. Octaves stop where a unit direction in 32 bits can no longer place them
   (`kPlanetDetailMaxFreq`); finer ground needs a local origin.
---------------------------------------------------------------------------------- */

// What shapes a terrain planet's surface (its look, `PlanetLook`).
struct PlanetSurface {
  float seed;       // 0..1
  float ocean;      // the share of the surface under its sea
  float craters;    // 0..1
  float maria;      // 0..1: basins of dark basalt that flooded the craters in them
  float volcanoes;  // 0..1: the share of its volcanoes that are active (include/volcano)
};

// The seed's own place in the noise.
vec3 planetSeedOffset(float seed) {
  return lavaSeedOffset(seed);
}

// A point over the unit sphere held as two parts, `hi + lo`: `hi` with at most 12 significant bits, so its
// product with a detail frequency (`kPlanetDetailFreq`, `kPlanetCraterFreq`, as few bits) is exact, and
// `lo` small, so its own product keeps a float's precision. Lattice places found from it
// (`planetLattice`) hold far finer than a float on the sphere itself, which resolves about 6e-8 of it.
// The terrain's patches give their centre so (from double precision) and their offset from it; a point
// held as a plain float has `lo` 0 and no more than a float's precision.
struct PlanetPoint {
  vec3 hi;
  vec3 lo;
};

PlanetPoint planetPoint(vec3 p) {
  return PlanetPoint(p, vec3(0.0));
}

// A value the compiler may not fold into the sums round it: fast math may reorder additions, and adding a
// large term before another's whole part is taken off loses the fraction's precision. `x` is a fraction
// (0..1), so the bound never changes it.
vec3 planetFraction(vec3 x) {
  return min(x, vec3(2.0));
}

// The lattice cell (whole numbers) and the place within it (0..1) of `p * freq + so`.
void planetLattice(PlanetPoint p, float freq, vec3 so, out vec3 cell, out vec3 place) {
  vec3 x = p.hi * freq;
  vec3 c = floor(x);
  vec3 soCell = floor(so);
  vec3 f = planetFraction(x - c) + planetFraction(so - soCell) + p.lo * freq;
  vec3 carry = floor(f);
  cell = c + soCell + carry;
  place = f - carry;
}

// As `planetLattice` for any frequency `freq` and an offset of any size `offset` (constant over a patch:
// rounding it shifts the whole field alike) plus `small`, a term that varies over the surface but stays
// modest. The frequency's top bits, times the point's 12, are exact; the rest of the product is small.
void planetLatticeAt(PlanetPoint p, float freq, vec3 offset, vec3 small, out vec3 cell, out vec3 place) {
  float unit = exp2(floor(log2(freq)) - 10.0);
  float top = round(freq / unit) * unit;
  vec3 x = p.hi * top;
  vec3 c = floor(x);
  vec3 offsetCell = floor(offset);
  vec3 f = planetFraction(x - c) + planetFraction(offset - offsetCell) + (p.hi * (freq - top) + p.lo * freq + small);
  vec3 carry = floor(f);
  cell = c + offsetCell + carry;
  place = f - carry;
}

float planetFbm(vec3 p, int octaves, float gain) {
  float a = 0.0, w = 0.5, tw = 0.0;
  for (int i = 0; i < octaves; ++i) {
    a += w * smoothNoise(p);
    tw += w;
    p = p * 2.03 + vec3(17.1, 5.3, 11.7);
    w *= gain;
  }
  return a / tw;
}

// Ridged noise: sharp crests where the noise crosses its middle, each octave weighted by the last
// (crests branch from crests, as mountain chains do).
float planetRidged(vec3 p, int octaves) {
  float a = 0.0, w = 0.5, tw = 0.0, prev = 1.0;
  for (int i = 0; i < octaves; ++i) {
    float n = 1.0 - abs(2.0 * smoothNoise(p) - 1.0);
    n *= n;
    a += w * n * prev;
    tw += w;
    prev = n;
    p = p * 2.1 + vec3(31.7, 2.9, 8.3);
    w *= 0.5;
  }
  return a / tw;
}

// `planetFbm` of `p * freq + offset + small` with `p` precise (`planetLatticeAt`).
float planetFbmAt(PlanetPoint p, float freq, vec3 offset, vec3 small, int octaves, float gain) {
  float a = 0.0, w = 0.5, tw = 0.0;
  for (int i = 0; i < octaves; ++i) {
    vec3 cell, place;
    planetLatticeAt(p, freq, offset, small, cell, place);
    a += w * smoothNoiseAt(cell, place);
    tw += w;
    freq *= 2.03;
    offset = offset * 2.03 + vec3(17.1, 5.3, 11.7);
    small *= 2.03;
    w *= gain;
  }
  return a / tw;
}

// `planetRidged` of `p * freq + offset` with `p` precise (`planetLatticeAt`).
float planetRidgedAt(PlanetPoint p, float freq, vec3 offset, int octaves) {
  float a = 0.0, w = 0.5, tw = 0.0, prev = 1.0;
  for (int i = 0; i < octaves; ++i) {
    vec3 cell, place;
    planetLatticeAt(p, freq, offset, vec3(0.0), cell, place);
    float n = 1.0 - abs(2.0 * smoothNoiseAt(cell, place) - 1.0);
    n *= n;
    a += w * n * prev;
    tw += w;
    prev = n;
    freq *= 2.1;
    offset = offset * 2.1 + vec3(31.7, 2.9, 8.3);
    w *= 0.5;
  }
  return a / tw;
}

// `planetCraters` of `p * freq + offset` with `p` precise (`planetLatticeAt`).
float planetCratersAt(PlanetPoint p, float freq, vec3 offset, float salt) {
  vec3 cell, place;
  planetLatticeAt(p, freq, offset, vec3(0.0), cell, place);
  float h = 0.0;
  for (int x = -1; x <= 1; ++x)
  for (int y = -1; y <= 1; ++y)
  for (int z = -1; z <= 1; ++z) {
    vec3 o = vec3(float(x), float(y), float(z));
    vec3 r = noise3(noise(vec4(cell + o, salt)) * 113.1);
    if (r.z < 0.35) continue;
    float radius = 0.12 + 0.33 * r.x * r.x;
    float d = length(place - (o + r)) / radius;
    if (d > 1.6) continue;
    float bowl = d < 1.0 ? (d * d - 1.0) * 0.8 : 0.0;
    float rim = exp(-pow2((d - 1.0) * 4.5)) * 0.35;
    h += (bowl + rim) * radius;
  }
  return h;
}

// Craters at one scale: a bowl and a raised rim round each, of its own size, some cells without one.
float planetCraters(vec3 p, float salt) {
  vec3 f = floor(p);
  float h = 0.0;
  for (int x = -1; x <= 1; ++x)
  for (int y = -1; y <= 1; ++y)
  for (int z = -1; z <= 1; ++z) {
    vec3 c = f + vec3(float(x), float(y), float(z));
    vec3 r = noise3(noise(vec4(c, salt)) * 113.1);
    if (r.z < 0.35) continue;
    float radius = 0.12 + 0.33 * r.x * r.x;
    float d = length(p - (c + r)) / radius;
    if (d > 1.6) continue;
    float bowl = d < 1.0 ? (d * d - 1.0) * 0.8 : 0.0;
    float rim = exp(-pow2((d - 1.0) * 4.5)) * 0.35;
    h += (bowl + rim) * radius;
  }
  return h;
}

// Craters as `planetCraters`, from integer hashes (`cellHash`): the detail's, at frequencies where the
// sine hashes lose their precision, at the place `place` (0..1) within the lattice cell `cell`. x their
// height, yzw its gradient over the place.
vec4 planetCratersFineDAt(vec3 cell, vec3 place, uint salt) {
  vec4 h = vec4(0.0);
  for (int x = -1; x <= 1; ++x)
  for (int y = -1; y <= 1; ++y)
  for (int z = -1; z <= 1; ++z) {
    vec3 offset = vec3(float(x), float(y), float(z));
    vec3 r = cellHash(cell + offset, salt);
    if (r.z < 0.35) continue;
    float radius = 0.12 + 0.33 * r.x * r.x;
    vec3 q = place - (offset + r);
    float dist = length(q);
    float d = dist / radius;
    if (d > 1.6) continue;
    float bowl = d < 1.0 ? (d * d - 1.0) * 0.8 : 0.0;
    float rim = exp(-pow2((d - 1.0) * 4.5)) * 0.35;
    h.x += (bowl + rim) * radius;
    // Over `p`: the profile's slope (d over the radius changes as 1 / radius along q).
    float slope = (d < 1.0 ? 1.6 * d : 0.0) - rim * 2.0 * 4.5 * 4.5 * (d - 1.0);
    h.yzw += slope * q / max(dist, 1e-9);
  }
  return h;
}

// The level below which `share` of a roughly normal field lies: where the sea's level sits for its
// share, or a cover's edge.
float planetSeaLevel(float share) {
  share = clamp(share, 0.001, 0.999);
  return 0.5 + 0.085 * log(share / (1.0 - share));
}

// -- Mountain belts --------------------------------------------------------------------------------------
// Where plates meet, mountains rise in a belt along the seam: here the line where a low noise field crosses
// its middle. The field over its slope along the surface is about the distance from that line (radians), so
// every belt is as wide along its length; its sign says which side a place is on. The crest stands back from
// the line over its steep front, a long back slope (or a plateau) behind it; foothills in parallel ridges
// before the front; major valleys run down across the belt; old belts are worn low (Earth's numbers: belts
// 150..700 km wide, crests 3..9 km, major valleys 30..100 km apart).
const float kBeltFreq = 1.25;        // the belts' field (cycles a unit of the radius): belts ~5000 km apart
const float kBeltCrest = 0.007;      // how far the crest stands back from the line (radians)
const float kBeltFront = 0.011;      // the front's half width
const float kBeltBack = 0.032;       // the back slope's half width
const float kBeltFoothills = 0.004;  // the foothills' ridges' spacing
const float kBeltValleys = 90.0;     // the major valleys' frequency (cycles a radian), and their next order's
const float kBeltValleys2 = 190.0;

// Stripes through cells of a lattice of `freq`, each cell's wave along `side` (unit, along the surface),
// blended across cells by distance (Johansen's phacelle, over 3D cells): their crests and troughs run across
// `side`. x the stripes' height (about -1..1), y their slope along `side` (same units, a cell's wavelength).
vec2 planetStripes(PlanetPoint p, float freq, vec3 so, vec3 side, uint salt) {
  vec3 cell, place;
  planetLattice(p, freq, so, cell, place);
  vec2 ph = vec2(0.0);
  float wt = 0.0;
  for (int k = 0; k < 27; ++k) {
    vec3 o = vec3(float(k % 3), float((k / 3) % 3), float(k / 9)) - 1.0;
    vec3 v = place - o - (0.25 + 0.5 * cellHash(cell + o, salt));
    float w = max(exp(-2.0 * dot(v, v)) - 0.0111, 0.0);
    float m = dot(v, side) * 6.2831853;
    ph += vec2(cos(m), sin(m)) * w;
    wt += w;
  }
  vec2 a = ph / max(wt, 1e-6);
  // The same amplitude wherever cells' stripes cross out of step.
  return a / max(0.5, length(a));
}

// A place's mountain belt: x the belt's uplift (0..1, its crest 1 where young and high), y the foothills'
// ridges' height (0..1), z how far down a major valley it lies (0 on the ridges between them, 1 on a valley's
// floor); `valleyGrad` z's slope along the surface (a radian).
vec3 planetBelt(PlanetPoint p, vec3 so, out vec3 valleyGrad) {
  vec3 n = normalize(p.hi + p.lo);
  vec3 cell, place;
  planetLattice(p, kBeltFreq, so * 0.5 + 300.0, cell, place);
  vec4 f = gradNoiseDAt(cell, place, 3100u) * vec4(1.0, vec3(kBeltFreq));
  planetLattice(p, kBeltFreq * 2.125, so * 0.5 + 310.0, cell, place);
  f += 0.4 * gradNoiseDAt(cell, place, 3101u) * vec4(1.0, vec3(kBeltFreq * 2.125));
  vec3 across = f.yzw - n * dot(f.yzw, n);
  float slope = length(across);
  float s = f.x / max(slope, 0.6);
  across /= max(slope, 1e-6);
  // The cross-section: the steep front, the crest, the back slope or plateau.
  float x = s - kBeltCrest;
  planetLattice(p, 3.0, so + 320.0, cell, place);
  float plateau = smoothstep(0.1, 0.6, gradNoiseAt(cell, place, 3102u));
  float body;
  if (x < 0.0) {
    body = exp(-x * x / (kBeltFront * kBeltFront));
  } else {
    float b = x / kBeltBack;
    float c = x / (0.3 * kBeltBack);
    body = mix(exp(-b * b), 0.72 * exp(-b * b * b * b) + 0.28 * exp(-c * c), plateau);
  }
  // Young belts high and sharp, old ones worn low; the crest rising and falling along the belt.
  planetLattice(p, 2.0, so + 330.0, cell, place);
  float young = smoothstep(-0.25, 0.35, gradNoiseAt(cell, place, 3103u));
  planetLattice(p, 35.0, so + 340.0, cell, place);
  float along = clamp(0.62 + 0.38 * gradNoiseAt(cell, place, 3104u), 0.2, 1.0);
  float amp = mix(0.22, 1.0, young) * along;
  float uplift = body * amp;
  // Foothills: ridges along the belt before its front.
  float fx = x + 1.3 * kBeltFront;
  float hills = exp(-fx * fx / (0.7 * kBeltFront * 0.7 * kBeltFront)) * amp;
  float r = 0.5 + 0.5 * cos(6.2831853 * x / kBeltFoothills);
  hills *= r * r;
  // Major valleys down the belt's flanks: stripes across the belt (their crests and troughs run down it), up
  // to just short of the divide (their heads cirques, passes between them), none out on the plain. Glaciers
  // left them troughs: a parabola across (the walls steepening upward from a broad floor), sharp ridges
  // (aretes) between them.
  vec3 side = cross(n, across);
  float valleys = 0.0;
  valleyGrad = vec3(0.0);
  if (uplift > 0.02) {
    vec2 v1 = planetStripes(p, kBeltValleys, so + 350.0, side, 3105u);
    vec2 v2 = planetStripes(p, kBeltValleys2, so + 360.0, side, 3106u);
    float v = 0.5 - 0.5 * (0.65 * v1.x + 0.35 * v2.x);
    // The stripes' height falls along `side` by 2 pi their frequency times their slope there.
    vec3 dv = 3.14159265 * (0.65 * kBeltValleys * v1.y + 0.35 * kBeltValleys2 * v2.y) * side;
    float t = clamp(v / 0.85, 0.0, 1.0);
    float fade = smoothstep(0.02, 0.25, uplift) * (1.0 - 0.5 * smoothstep(0.92, 1.0, body));
    valleys = (1.0 - (1.0 - t) * (1.0 - t)) * fade;
    valleyGrad = 2.0 * (1.0 - t) / 0.85 * fade * dv;
  }
  return vec3(uplift, hills, valleys);
}

// -- Erosion --------------------------------------------------------------------------------------------
// Gullies cut down a slope, octave by octave (after Rune Skovbo Johansen's erosion filter): each octave's
// stripes run down the slope so far, their troughs gullies and crests spurs. Where the slope is gentle (a
// ridge's top, a valley's floor) an octave gives way to a fade target from the altitude instead, raising
// peaks and lowering floors, so ridges stay sharp and floors smooth; each octave's own ridges and creases
// stop the finer ones there, so gullies branch from the coarser ones' flanks. The orienting slope takes the
// stripes' slope's sign only, so gullies run straight down rather than along their own sides.
const int kErosionOctaves = 4;
const float kErosionGully = 0.5;   // the gullies' depth against the fade target's
const float kErosionDetail = 1.5;  // how soon a coarser octave's ridges and creases stop the finer ones
const float kErosionSlope = 150.0; // the slope (land a radian) at which gullies cut fully

float erosionEaseOut(float t) {
  t = 1.0 - clamp(t, 0.0, 1.0);
  return 1.0 - t * t;
}

float erosionPowInv(float t, float e) {
  return 1.0 - pow(1.0 - clamp(t, 0.0, 1.0), e);
}

// The height (land) erosion adds to ground of slope `grad` (land a radian, any direction; its part along the
// surface counts) whose altitude between its valleys (-1) and its peaks (1) is `fade`: octaves from `freq`
// (cycles a radian) and `amp` (land), each twice as fine and half as high.
float planetErosion(PlanetPoint p, vec3 so, vec3 n, vec3 grad, float fade, float freq, float amp) {
  vec3 g = grad - n * dot(grad, n);
  float mask = erosionEaseOut(length(g) / kErosionSlope);
  float h = 0.0;
  for (int i = 0; i < kErosionOctaves; ++i) {
    float gl = length(g);
    vec3 down = gl > 1e-6 ? g / gl : normalize(cross(n, vec3(0.267, 0.534, 0.802)));
    vec2 s = planetStripes(p, freq, so + 400.0 + 17.0 * float(i), cross(n, down), 4000u + uint(i));
    float faded = mix(fade, s.x, mask);
    h += amp * mix(fade, kErosionGully * s.x, mask);
    // Straight gullies: the stripes' slope near its sign alone (a triangle wave's, its turn rounded so the
    // finer octaves' direction never jumps).
    float sl = clamp(3.0 * s.y, -1.0, 1.0);
    g -= amp * kErosionGully * mask * 6.2831853 * freq * sl * cross(n, down);
    mask = erosionPowInv(mask, kErosionDetail) * erosionEaseOut(2.0 * abs(s.y));
    fade = faded;
    freq *= 2.0;
    amp *= 0.5;
  }
  return h;
}

// The terrain at `p` (unit), `so` its seed's offset: x its height, y its variation (moisture and rock).
// Its noise is laid over q = p * 1.7 + so, each field at its own scale of q, evaluated from the precise point
// (`planetLatticeAt`): the ground holds its shape to the centimetre on any world.
vec2 planetTerrain(PlanetPoint p, vec3 so, PlanetSurface s) {
  const float qf = 1.7;
  // Continents: a domain-warped field, broad basins and steep shelves.
  vec3 warp = vec3(planetFbmAt(p, qf, so + 1.7, vec3(0.0), 3, 0.5), planetFbmAt(p, qf, so + 9.2, vec3(0.0), 3, 0.5),
                   planetFbmAt(p, qf, so + 23.1, vec3(0.0), 3, 0.5)) - 0.5;
  float c = planetFbmAt(p, qf, so, 1.6 * warp, 7, 0.52);
  float level = s.ocean > 0.0 ? planetSeaLevel(s.ocean) : 0.2;
  float shape = (c - level) / max(0.05, 0.8 - level);
  // A world with seas wears its continents down: they lie mostly low, rising slowly inland to uplands of
  // ~2 km on an Earth (its land's mean ~0.8 km), and the high ground is its mountain belts'. A dry world
  // keeps its continents' full relief.
  float inland = clamp(shape, 0.0, 1.0);
  float land = shape;
  if (s.ocean > 0.0 && shape > 0.0) land = 0.09 * inland + 0.13 * inland * inland * inland;
  // Mountains: belts where plates meet (`planetBelt`). The belt's uplift is only how high its ground can
  // reach; under it massifs (~45 km on an Earth) carved by erosion's gullies into ridges and spurs stand
  // over their valleys, and the major valleys down its flanks cut it further. Elsewhere old hills worn low.
  // A belt thickens the crust under it, raising the land a little.
  vec3 valleyGrad;
  vec3 belt = planetBelt(p, so, valleyGrad);
  float mountains = 0.08 * belt.y;
  if (belt.x > 0.02) {
    // The range's massifs: smooth noise (and its slope) for erosion to carve.
    vec3 n = normalize(p.hi + p.lo);
    vec3 cell, place;
    planetLattice(p, 140.0, so * 3.0 + 70.0, cell, place);
    vec4 m = gradNoiseDAt(cell, place, 3200u) * vec4(1.0, vec3(140.0));
    planetLattice(p, 290.0, so * 3.0 + 75.0, cell, place);
    m += 0.45 * gradNoiseDAt(cell, place, 3201u) * vec4(1.0, vec3(290.0));
    float r = clamp(0.5 + 0.75 * m.x, 0.0, 1.0);
    // Crests ~4..6 km on a young belt. A range's summits reach about one level (its summit level), the massifs
    // varying it by a quarter; its relief is the valleys cut into it: the major valleys down to a fifth of the
    // range's height, their floors smooth (erosion's fade target their floor), their walls carved by gullies
    // running down them, and between them the ridges' gullies cutting their own.
    float top = 0.65 * belt.x;
    float peak = top * (0.75 + 0.25 * r);
    float floorH = 0.2 * top;
    float z = belt.z;
    vec3 grad = top * 0.25 * 0.75 * m.yzw * (1.0 - z) + (floorH - peak) * valleyGrad;
    float fade = mix(mix(1.0 - 2.0 * z, 2.0 * r - 1.0, 0.3), -1.0, z * z);
    mountains += mix(peak, floorH, z)
                 + planetErosion(p, so, n, grad, fade, 560.0, 0.14 * top * (1.0 - 0.5 * z));
  }
  float oldHills = 0.1 * planetRidgedAt(p, qf * 3.0, so * 3.0 + 80.0, 6) * (1.0 - belt.x);
  land += (mountains + oldHills) * smoothstep(-0.02, 0.12, shape) + 0.06 * belt.x;
  // The highest summits ease toward the top of the range rather than flattening at it.
  if (land > 0.85) land = 0.85 + 0.15 * tanh((land - 0.85) / 0.15);
  // Maria: broad basins, lowered and smoothed (lava filled them and the craters in them).
  float mare = 0.0;
  if (s.maria > 0.0) {
    float b = planetFbmAt(p, qf * 0.7, so * 0.7 + 150.0, 0.6 * warp, 4, 0.5);
    // From a sixth of the surface (maria 0) to a third and more (maria 1), as fbm spreads.
    float edge = 0.6 - 0.1 * s.maria;
    mare = smoothstep(edge, edge + 0.03, b);
    land = mix(land, 0.04 + 0.05 * (c - 0.5), mare);
  }
  // Craters at two scales; the maria hold only the small, younger ones.
  if (s.craters > 0.0) {
    land += s.craters * (0.9 * (1.0 - mare) * planetCratersAt(p, 6.0, so, 1.3)
                         + 0.6 * planetCratersAt(p, 17.0, so, 7.7));
  }
  float h = land >= 0.0 ? 0.5 + 0.5 * clamp(land, 0.0, 1.0) : 0.5 - 0.5 * clamp(-land * 1.5, 0.0, 1.0);
  float variation = planetFbmAt(p, qf * 2.6, so * 2.6 + 90.0, warp, 5, 0.55);
  // The maria's mark on the ground's shade, below every variation.
  variation = mix(variation, 0.15 * variation, mare);
  return vec2(h, variation);
}

// The terrain's height with its volcanoes' cones (as baked): x the height, y the distance to a vent's
// lava (include/volcano), z the variation.
vec3 planetBaseHeight(PlanetPoint p, PlanetSurface s) {
  vec3 so = planetSeedOffset(s.seed);
  vec2 t = planetTerrain(p, so, s);
  vec3 o = vec3(t.x, 1e9, t.y);
  if (s.volcanoes > 0.0) {
    vec2 v = volcanoField(p.hi, p.lo, s.seed, s.volcanoes);
    o.x = min(1.0, o.x + v.x);
    o.y = v.y;
  }
  return o;
}

vec3 planetBaseHeight(vec3 p, PlanetSurface s) {
  return planetBaseHeight(planetPoint(p), s);
}

// The terrain geometry's relief as a share of the far body's (whose slopes exaggerate the ground so it
// reads from space): mountains at a lifelike height. The far body's shading comes down to it as the body
// grows on screen (`planetReliefShare`), so the two agree where the terrain takes over.
const float kPlanetTerrainRelief = 0.25;

// The far body's relief as a share of its full exaggeration, for its radius on screen in pixels: all of it
// while small, the terrain's (`kPlanetTerrainRelief`) from about the size the terrain takes over at.
float planetReliefShare(float radiusPx) {
  return mix(1.0, kPlanetTerrainRelief, smoothstep(40.0, 170.0, radiusPx));
}

// The detail's octaves past the bake's finest (the mountains' 208 and the craters' 17 a radian): each about
// 2.07 times the last's frequency (over the unit sphere), rounded to 12 significant bits.
const int kPlanetDetailOctaves = 14;
const float kPlanetDetailFreq[14] = float[14](440.0, 910.75, 1885.5, 3903.0, 8078.0, 16720.0, 34608.0,
  71648.0, 148352.0, 307072.0, 635648.0, 1315840.0, 2722816.0, 5638144.0);
// The smaller craters' scales, three times the last's frequency each.
const float kPlanetCraterFreq[5] = float[5](51.0, 153.0, 459.0, 1377.0, 4132.0);
// The first detail octave that falls off faster than the rest (a wavelength of about 180 m on an Earth-sized
// world).
const int kPlanetSmoothFrom = 6;
// The first detail octave's height (units of `h`), and each further one's share of the last's.
const float kPlanetDetailAmp = 0.047;
const float kPlanetDetailGain = 0.6;
// How much an octave lessens where the coarser ones slope (1 / (1 + k slope^2)), and the planet radii a unit
// of height is in the terrain's geometry (an Earth-like relief's) that slope is measured at.
const float kPlanetErosion = 1.5;
const float kPlanetErosionRelief = 0.003;
// How far each octave's place moves along the coarser ones' slope, in its own wavelengths a unit of slope.
const float kPlanetSelfWarp = 0.8;
// How far from a ridge's crest (in the noise's own values) the slope the finer octaves follow eases off.
const float kPlanetCrestSoft = 0.15;
// The finest detail octave's frequency evaluated.
const float kPlanetDetailMaxFreq = 2.0e6;

// The mean of a detail octave's ridge, (1 - |gradNoise|)^2, alone (the first) and weighted by the crest
// beneath it (each further one): subtracted, each octave averages 0, so the detail roughens the ground
// without lifting it, and fading it in or out leaves the ground's mean where it was.
const float kPlanetRidgeMeanFirst = 0.602;
const float kPlanetRidgeMean = 0.458;

// The terrain's detail at `p` (over the unit sphere), on ground of height `h`, between two footprints
// (radians): what a sample of footprint `foot` shows and one of `coarseFoot` does not, in the same units as
// `h`, 0 on average (x), and its gradient over `p` (yzw).
// Rough ridges everywhere on land, rougher high up, and small craters; under the sea none. Each octave fades
// out as its wavelength nears a footprint, so the band holds the octaves between the two; none is evaluated
// past `kPlanetDetailMaxFreq`.
// `exact` false: the slope the band's octaves follow is gathered from a few octaves above the band only, not
// from the coarsest: cheaper, for shading, where the band need not match any other.
vec4 planetDetailBandDAt(PlanetPoint pp, float h, float foot, float coarseFoot, PlanetSurface s, bool exact) {
  float onLand = smoothstep(0.495, 0.505, h);
  if (onLand <= 0.0) return vec4(0.0);
  uint salt = uint(s.seed * 65535.0) + 900u;
  vec3 so = planetSeedOffset(s.seed);
  vec3 p = pp.hi + pp.lo;
  // Continuing the mountains' series: each octave `kPlanetDetailGain` of the last's height at about twice
  // its frequency (slopes steepening toward the smaller scales, as eroded land's: hills on the plains,
  // crags in the mountains), crests weighted by the crest beneath them.
  // Plains on low ground, rougher land higher up, and across both regions of smooth and of broken
  // country, a few hundred kilometres across on an Earth-sized world (so broad that their own slope is
  // left out of the gradient).
  float region = smoothstep(-0.35, 0.45, gradNoise(p * 24.0 + so, salt + 60u));
  float high = smoothstep(0.5, 0.8, h);
  float rough = (0.35 + 0.65 * high) * mix(0.3, 1.2, region);
  // Below a couple of hundred metres the ground is not as rough as above (soil and scree smooth it): each
  // octave from `kPlanetSmoothFrom` on falls off faster than the last, most on low, smooth country.
  float smoothing = mix(0.55, 0.85, max(high, smoothstep(0.3, 0.9, region)));
  // Octaves the coarse footprint shows whole add nothing to the band. With nothing in the footprint `foot`
  // of the first octave it does not show whole (and no craters), there is no band.
  int first = 0;
  while (first + 1 < kPlanetDetailOctaves && detailFade(coarseFoot, kPlanetDetailFreq[first + 1]) >= 1.0) {
    ++first;
  }
  int next = min(first + 1, kPlanetDetailOctaves - 1);
  if (first > 0 && s.craters <= 0.0 && detailFade(foot, kPlanetDetailFreq[next]) <= 0.0) {
    return vec4(0.0);
  }
  vec4 a = vec4(0.0), prev = vec4(1.0, 0.0, 0.0, 0.0);
  // Erosion's mark: each octave less where the coarser ones already slope (in the ground's true slope,
  // the geometry's relief), so flanks smooth out while crests and flats keep their roughness. That slope is
  // every coarser octave's whole (`slopeSum`), whatever the footprints: so each octave is the same in every
  // band it is part of, and a patch's ground less its band is its parent's ground exactly. The octaves
  // before the band are evaluated for it alone.
  float slopeScale = kPlanetErosionRelief * rough;
  vec3 slopeSum = vec3(0.0);
  for (int i = exact ? 0 : max(first - 3, 0); i < kPlanetDetailOctaves; ++i) {
    float freq = kPlanetDetailFreq[i];
    if (freq > kPlanetDetailMaxFreq) break;
    float fade = detailFade(foot, freq);
    if (fade <= 0.0) break;
    // The octaves the coarse footprint shows still set the crests and slope the finer ones follow.
    fade = max(fade - detailFade(coarseFoot, freq), 0.0);
    // Each octave's place moved along the slope the coarser ones built (a share of its own wavelength): its
    // ridges bend round the coarser ground, as valleys wind between hills.
    vec3 warp = slopeSum * (slopeScale * kPlanetSelfWarp / freq);
    vec3 cell, place;
    planetLattice(PlanetPoint(pp.hi, pp.lo + warp), freq, so, cell, place);
    vec4 g = gradNoiseDAt(cell, place, salt + uint(i));
    // The ridge (1 - |g|)^2 and its gradient.
    float ridge = 1.0 - abs(g.x);
    vec4 n = vec4(ridge * ridge, -2.0 * ridge * sign(g.x) * freq * g.yzw);
    vec4 weighted = vec4(n.x * prev.x, n.yzw * prev.x + n.x * prev.yzw);
    float slope2 = dot(slopeSum, slopeSum) * slopeScale * slopeScale;
    float amp = kPlanetDetailAmp * pow(kPlanetDetailGain, float(i))
              * pow(smoothing, max(float(i - kPlanetSmoothFrom), 0.0)) / (1.0 + kPlanetErosion * slope2);
    // The slope the finer octaves follow eases to nothing at a ridge's crest, where the ridge's own slope
    // turns over at once: a slope that jumped there would move the finer octaves (and their amplitude)
    // at once too, a cliff along every crest.
    slopeSum += amp * prev.x * (-2.0 * ridge * (g.x / (abs(g.x) + kPlanetCrestSoft)) * freq) * g.yzw;
    if (fade > 0.0) {
      a += fade * amp * (weighted - vec4(i == 0 ? kPlanetRidgeMeanFirst : kPlanetRidgeMean, 0.0, 0.0, 0.0));
    }
    prev = vec4(mix(1.0, n.x, 0.6), 0.6 * n.yzw);
  }
  a *= rough;
  // Smaller craters, each scale a little shallower relative to its size than the last (as real crater
  // counts: many more small ones).
  if (s.craters > 0.0) {
    float ca = 0.6 * 17.0 / 51.0;
    for (int i = 0; i < 5; ++i) {
      float cf = kPlanetCraterFreq[i];
      if (cf > kPlanetDetailMaxFreq) break;
      float fade = detailFade(foot, cf * 4.0);
      if (fade <= 0.0) break;
      fade -= detailFade(coarseFoot, cf * 4.0);
      if (fade > 0.0) {
        vec3 cell, place;
        planetLattice(pp, cf, so, cell, place);
        vec4 c = planetCratersFineDAt(cell, place, salt + 40u + uint(i));
        a += fade * s.craters * ca * vec4(c.x, cf * c.yzw);
      }
      ca *= 0.3;
    }
  }
  return a * onLand;
}

vec4 planetDetailBandD(PlanetPoint pp, float h, float foot, float coarseFoot, PlanetSurface s) {
  return planetDetailBandDAt(pp, h, foot, coarseFoot, s, true);
}

// The band's detail alone (`planetDetailBandD` without its gradient).
float planetDetailBand(PlanetPoint p, float h, float foot, float coarseFoot, PlanetSurface s) {
  return planetDetailBandD(p, h, foot, coarseFoot, s).x;
}

// The terrain's detail at `p` for a footprint of `foot` radians: all of it the footprint shows (the band
// down from no footprint at all).
float planetDetail(vec3 p, float h, float foot, PlanetSurface s) {
  return planetDetailBand(planetPoint(p), h, foot, 1e30, s);
}

// The surface's height at `p` (unit) for a footprint of `foot` radians: the terrain with its volcanoes,
// and its detail.
float planetHeight(vec3 p, float foot, PlanetSurface s) {
  float h = planetBaseHeight(p, s).x;
  return h + planetDetail(p, h, foot, s);
}

#endif
