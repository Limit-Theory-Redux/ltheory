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
   carries the mountains' crests and the craters further down in scale (its hills and
   dunes as large in metres on every world, `planetSized`), each octave fading out as its
   wavelength nears the footprint (`detailFade`), so it never aliases. Octaves stop where a
   unit direction in 32 bits can no longer place them (`kPlanetDetailMaxFreq`); finer ground
   needs a local origin.
---------------------------------------------------------------------------------- */

// What shapes a terrain planet's surface (its look, `PlanetLook`).
struct PlanetSurface {
  float seed;       // 0..1
  float ocean;      // the share of the surface under its sea
  float craters;    // 0..1
  float maria;      // 0..1: basins of dark basalt that flooded the craters in them
  float volcanoes;  // 0..1: the share of its volcanoes that are active (include/volcano)
  float dunes;      // 0..1: its sand's supply (0 none): sand seas on its low ground and their dunes
  float lowlands;   // 0..1: how far its continents are worn down to low plains (Earth 1; 0 their full relief)
  float size;       // its radius in Earth radii: its detail's sizes in metres are an Earth's (`planetSized`)
  float lava;       // 0..1: how much of a lava world's lava shows (include/lava_field; 0 none)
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

// The middle of the texel `uv` (0..1) lies in, of `n` a side. A pass over a face interpolates its uv a little off a
// texel's middle, by an amount of its own; on a valley's wall that moves the ground by tens of metres.
vec2 planetTexel(vec2 uv, float n) {
  return (floor(uv * n) + 0.5) / n;
}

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
// its middle. The field over its slope along the surface is about the distance from that line (radians); its
// sign says which side a place is on. The crest stands back from the line over its steep front, a long back
// slope (or a plateau) behind it. A belt swells, narrows and ends along its length, a lower range leaves it and comes
// back, and its mountains stand in chains side by side, each a few hundred kilometres long; foothills in broken
// ridges lie before the front; valleys run down the chains' flanks and round their massifs; old belts are worn low
// (Earth's numbers: belts 150..900 km wide, as the Andes are along their length, crests 3..9 km, chains ~100 km
// apart). Bodies much smaller than Mars never had plates, and have none.
const float kBeltFreq = 1.25;        // the belts' field (cycles a unit of the radius): belts ~5000 km apart
const float kBeltCrest = 0.007;      // how far the crest stands back from the line (radians)
const float kBeltFront = 0.011;      // the front's half width
const float kBeltBack = 0.032;       // the back slope's half width
const float kBeltWidest = 3.6;       // how much wider than these a belt gets
const float kBeltBends = 0.012;      // how far the line bends to and fro on the scale of its chains
const float kBeltChains = 59.0;      // the chains' frequency (cycles a radian): ~110 km apart on an Earth
const float kBeltBranch = 0.03;      // the half width of the lower range beside it
const float kBeltFoothills = 0.006;  // the foothills' ridges' spacing

// Stripes `freq` cycles a radian through cells of a lattice `waves` of their wavelengths across, each cell's
// wave along `side` (unit, along the surface), blended across cells by distance (Johansen's phacelle, over 3D
// cells): their crests and troughs run across `side`, breaking where cells meet out of step. x the stripes'
// height (about -1..1), y their slope along `side` (same units, a wavelength).
vec2 planetStripes(PlanetPoint p, float freq, float waves, vec3 so, vec3 side, uint salt) {
  vec3 cell, place;
  planetLattice(p, freq / waves, so, cell, place);
  vec2 ph = vec2(0.0);
  float wt = 0.0;
  for (int k = 0; k < 27; ++k) {
    vec3 o = vec3(float(k % 3), float((k / 3) % 3), float(k / 9)) - 1.0;
    vec3 v = place - o - (0.25 + 0.5 * cellHash(cell + o, salt));
    float w = max(exp(-2.0 * dot(v, v)) - 0.0111, 0.0);
    float m = dot(v, side) * 6.2831853 * waves;
    ph += vec2(cos(m), sin(m)) * w;
    wt += w;
  }
  vec2 a = ph / max(wt, 1e-6);
  // The same amplitude wherever cells' stripes cross out of step.
  return a / max(0.5, length(a));
}

vec2 planetStripes(PlanetPoint p, float freq, vec3 so, vec3 side, uint salt) {
  return planetStripes(p, freq, 1.0, so, side, salt);
}

// Smooth noise `freq` cycles a unit of the radius, and its slope a radian.
vec4 beltNoiseD(PlanetPoint p, float freq, vec3 so, uint salt) {
  vec3 cell, place;
  planetLattice(p, freq, so, cell, place);
  return gradNoiseDAt(cell, place, salt) * vec4(1.0, vec3(freq));
}

float beltNoise(PlanetPoint p, float freq, vec3 so, uint salt) {
  vec3 cell, place;
  planetLattice(p, freq, so, cell, place);
  return gradNoiseAt(cell, place, salt);
}

// A place's mountain belt on a world of `size` Earth radii: x the belt's uplift (0..1, its crest 1 where young and
// high), y the foothills' ridges' height (0..1); `uphill` the way up toward its chains' crests and its divide
// (along the surface, at most 1 long, 0 on a crest).
vec2 planetBelt(PlanetPoint p, vec3 so, float size, out vec3 uphill) {
  uphill = vec3(0.0);
  float plates = smoothstep(0.3, 0.6, size);
  if (plates <= 0.0) return vec2(0.0);
  vec3 n = normalize(p.hi + p.lo);
  vec4 f = beltNoiseD(p, kBeltFreq, so * 0.5 + 300.0, 3100u);
  f += 0.25 * beltNoiseD(p, kBeltFreq * 2.125, so * 0.5 + 310.0, 3101u);
  f += 0.06 * beltNoiseD(p, 6.25, so * 0.5 + 315.0, 3110u);
  vec3 across = f.yzw - n * dot(f.yzw, n);
  float slope = length(across);
  float s = f.x / max(slope, 0.7);
  // Past the widest belt's foot there is none.
  if (s < -4.0 * kBeltWidest * kBeltFront || s > 3.5 * kBeltWidest * kBeltBack) return vec2(0.0);
  across /= max(slope, 1e-6);
  float swell = beltNoise(p, 13.0, so + 345.0, 3106u);
  float wide = clamp(1.6 * exp2(2.2 * beltNoise(p, 4.0, so + 350.0, 3105u) + 0.9 * swell), 0.5, kBeltWidest);
  vec4 bend = beltNoiseD(p, 21.0, so + 355.0, 3109u);
  across = normalize(across + kBeltBends * (bend.yzw - n * dot(bend.yzw, n)));
  // The cross-section: the steep front, the crest, the back slope or plateau.
  float x = (s + kBeltBends * bend.x) / wide - kBeltCrest;
  float plateau = smoothstep(0.1, 0.6, beltNoise(p, 3.0, so + 320.0, 3102u));
  float body;
  if (x < 0.0) {
    body = exp(-x * x / (kBeltFront * kBeltFront));
  } else {
    float b = x / kBeltBack;
    float c = x / (0.3 * kBeltBack);
    body = mix(exp(-b * b), 0.72 * exp(-b * b * b * b) + 0.28 * exp(-c * c), plateau);
  }
  // Young belts high and sharp, old ones worn low; the crest rising and falling along the belt, and the belt ending.
  float young = smoothstep(-0.25, 0.35, beltNoise(p, 2.0, so + 330.0, 3103u));
  float along = clamp(0.66 + 0.4 * swell + 0.3 * beltNoise(p, 35.0, so + 340.0, 3104u), 0.1, 1.0);
  float ends = beltNoise(p, 3.5, so + 335.0, 3112u);
  float amp = plates * mix(0.25, 1.0, young) * along * smoothstep(-0.2, 0.12, ends);
  // A lower range beside it that wanders off and joins it again, whole in some places and gone in others.
  float stray = beltNoise(p, 4.5, so + 380.0, 3113u);
  float bx = (s + kBeltBends * bend.x - 0.09 - 0.12 * stray) / (kBeltBranch * (1.0 + 0.5 * swell));
  float branch = exp(-bx * bx);
  float high = 0.55 * plates * mix(0.3, 1.0, young) * along * smoothstep(-0.12, 0.28, ends + 0.6 * swell)
             * smoothstep(-0.9, -0.4, stray) * branch;
  float beside = smoothstep(0.35, 0.65, high / max(high + body * amp, 1e-4));
  high = max(high, body * amp);
  // Their chains, side by side along the belt, each breaking off where the next begins.
  vec2 wave = planetStripes(p, kBeltChains, so + 360.0, across, 3107u);
  float chain = 0.5 + 0.5 * wave.x;
  // Foothills: ridges along the belt before its front.
  float fx = x + 1.3 * kBeltFront;
  float hills = exp(-fx * fx / (0.7 * kBeltFront * 0.7 * kBeltFront)) * amp
                * smoothstep(-0.2, 0.5, beltNoise(p, 45.0, so + 375.0, 3111u));
  float r = 0.5 + 0.5 * cos(6.2831853 * (x * wide / kBeltFoothills + 0.9 * beltNoise(p, 70.0, so + 370.0, 3108u)));
  hills *= r * r;
  uphill = -clamp(0.9 * wave.y + 0.8 * (1.0 - beside) * clamp(x / (0.4 * kBeltFront), -1.0, 1.0), -1.0, 1.0) * across;
  return vec2(high * mix(mix(0.35, 0.7, saturate(0.5 + swell)), 1.0, chain), hills);
}

// -- Erosion --------------------------------------------------------------------------------------------
// Gullies cut down a slope, octave by octave (after Rune Skovbo Johansen's erosion filter): each octave's stripes
// run down the slope so far, their troughs gullies and crests spurs. Where the slope is gentle (a valley's floor)
// and near a crest an octave gives way to a level instead, and each octave's own ridges and creases stop the finer
// ones there, so floors stay smooth and gullies branch from the coarser ones' flanks. That level stands only a
// little over the gullies' middle: held up in full, a crest would be a wall of even height on gentle ground. The
// orienting slope takes the stripes' slope's sign only, so gullies run straight down rather than along their own
// sides.
const float kErosionDetail = 1.5;   // how soon a coarser octave's ridges and creases stop the finer ones
const float kErosionSlope = 120.0;  // the slope (land a radian) at which gullies cut fully
const float kErosionFade = 0.15;    // how far an octave's ridges stay raised, its creases sunk, under the finer ones
const float kErosionCrest = 0.35;   // how far the ground's own crests stand over the gullies' middle
const float kErosionRound = 2.5;    // how many footprints a ridge is rounded over

float erosionEaseOut(float t) {
  t = 1.0 - clamp(t, 0.0, 1.0);
  return 1.0 - t * t;
}

float erosionPowInv(float t, float e) {
  return 1.0 - pow(1.0 - clamp(t, 0.0, 1.0), e);
}

vec3 erosionPowInv(vec3 t, float e) {
  return 1.0 - pow(1.0 - clamp(t, 0.0, 1.0), vec3(e));
}

// The height (land) erosion adds to ground of slope `grad` (land a radian, any direction; its part along the
// surface counts): `octaves` (up to 8) from `freq` (cycles a radian) and `amp` (land), each twice as fine and half
// as high. They fade out toward the ground's own crests, `flank` 0 on one and 1 where they cut in full. As fine as
// each of three footprints shows it (radians; 0 all of it): on a mesh whose vertices lie a footprint apart a ridge
// is as round as they can hold (sharper, each would fall to one side or the other of it, and the ridge to teeth),
// and gullies too fine for them are left out. The gullies run the same way at every footprint.
vec3 planetErosion(PlanetPoint p, vec3 so, vec3 n, vec3 grad, vec3 flank, float freq, float amp, int octaves,
                   vec3 foot) {
  vec3 g = grad - n * dot(grad, n);
  float mask = erosionEaseOut(length(g) / kErosionSlope);
  vec3 cut = mask * flank, fade = vec3(kErosionCrest);
  vec3 h = vec3(0.0);
  for (int i = 0; i < 8; ++i) {
    if (i >= octaves) break;
    float gl = length(g);
    vec3 down = gl > 1e-6 ? g / gl : normalize(cross(n, vec3(0.267, 0.534, 0.802)));
    vec2 s = planetStripes(p, freq, so + 400.0 + 17.0 * float(i), cross(n, down), 4000u + uint(i));
    vec3 seen = s.x * (1.0 - smoothstep(0.1, 0.3, foot * freq));
    h += amp * mix(fade, seen, cut);
    fade = mix(fade, kErosionFade * seen, cut);
    // As far off a ridge's or a crease's line as the place lies, but round over a few footprints either side of it:
    // over one alone, a ridge that runs across the mesh's grid still shows its vertices as beads. The finer octaves
    // come back over a quarter of a wave, so a ridge falls off on a slope like its flanks' and stands up as no wall.
    vec3 round0 = kErosionRound * 6.2831853 * freq * foot;
    vec3 off = sqrt(s.y * s.y + round0 * round0) - round0;
    cut = erosionPowInv(cut, kErosionDetail) * (1.0 - pow2(1.0 - clamp(off, 0.0, 1.0)));
    // Straight gullies: the stripes' slope near its sign alone (a triangle wave's, its turn rounded so the
    // finer octaves' direction never jumps).
    float sl = clamp(3.0 * s.y, -1.0, 1.0);
    g -= amp * mask * 6.2831853 * freq * sl * cross(n, down);
    mask = erosionPowInv(mask, kErosionDetail) * erosionEaseOut(abs(s.y));
    freq *= 2.0;
    amp *= 0.5;
  }
  return h;
}

const float kCrestWidth = 2.4e-4;  // how far off a crest (radians, ~1.5 km on an Earth) the gullies cut in full

// A range's massifs: ridges where noise crosses its middle, in three sizes (crests ~40, ~18 and ~8 km apart on an
// Earth), the finer ones off the coarser ones' flanks and crests, so a crest rises to summits and sinks to saddles
// where they meet it. Their height (0 the lowest valley to about 1) as each of the footprints `foot` shows it;
// `grad` its slope a radian, as gullies follow it; `flank` how far off a crest the place lies (0 on one, 1 from
// `kCrestWidth` on).
vec3 planetMassifs(PlanetPoint p, vec3 so, vec3 n, vec3 foot, out vec3 grad, out vec3 flank) {
  // The place moves to and fro, so no crest runs in a smooth arc.
  vec3 side = normalize(cross(n, vec3(0.267, 0.534, 0.802)));
  vec3 fore = cross(n, side);
  p.lo += 1.6e-3 * (side * beltNoise(p, 260.0, so + 71.0, 3204u) + fore * beltNoise(p, 260.0, so + 72.0, 3205u))
        + 5e-4 * (side * beltNoise(p, 900.0, so + 73.0, 3206u) + fore * beltNoise(p, 900.0, so + 74.0, 3207u));
  vec3 h = vec3(0.0), weight = vec3(1.0);
  grad = vec3(0.0);
  flank = vec3(1.0);
  float freq = 78.0, amp = 0.3;
  for (int i = 0; i < 3; ++i) {
    vec4 m = beltNoiseD(p, freq, so * 3.0 + 70.0 + 5.0 * float(i), 3200u + uint(i));
    vec3 round0 = 0.02 + kErosionRound * freq * foot;
    vec3 away = sqrt(m.x * m.x + round0 * round0);
    // Steep under its crest, gentler down to its valley.
    vec3 fall = 1.0 - min(1.4 * (away - round0), 1.0);
    vec3 ridge = fall * (0.6 + 0.4 * fall);
    h += amp * weight * ridge;
    // Its slope as the gullies follow it turns over smoothly at a crest and dies away at a valley's foot: they would
    // break along any line where it jumped.
    grad -= amp * weight.x * 2.2 * fall.x * m.x / sqrt(m.x * m.x + pow2(freq * kCrestWidth)) * m.yzw;
    flank *= min((away - round0) / (2.0 * freq * kCrestWidth), 1.0);
    weight = 0.35 + 0.65 * ridge;
    freq *= 2.2;
    amp *= 1.2;
  }
  return h;
}

// The terrain at `p` (unit), `so` its seed's offset: x its height, y its variation (moisture and rock).
// Its noise is laid over q = p * 1.7 + so, each field at its own scale of q, evaluated from the precise point
// (`planetLatticeAt`): the ground holds its shape to the centimetre on any world. `coarser`: how much higher it is as
// each of the footprints `foot` shows it (`planetErosion`).
vec2 planetTerrain(PlanetPoint p, vec3 so, PlanetSurface s, vec2 foot, out vec2 coarser) {
  const float qf = 1.7;
  // Continents: a domain-warped field, broad basins and steep shelves.
  vec3 warp = vec3(planetFbmAt(p, qf, so + 1.7, vec3(0.0), 3, 0.5), planetFbmAt(p, qf, so + 9.2, vec3(0.0), 3, 0.5),
                   planetFbmAt(p, qf, so + 23.1, vec3(0.0), 3, 0.5)) - 0.5;
  float c = planetFbmAt(p, qf, so, 1.6 * warp, 7, 0.52);
  float level = s.ocean > 0.0 ? planetSeaLevel(s.ocean) : 0.2;
  float shape = (c - level) / max(0.05, 0.8 - level);
  // Worn continents (`lowlands`) lie mostly low, rising slowly inland to uplands of ~2..3 km on an Earth,
  // and the high ground is their mountain belts' (Earth's land: median ~420 m, mean ~800 m, a tenth above
  // ~2 km). Unworn ones keep their full relief.
  float inland = clamp(shape, 0.0, 1.0);
  float land = shape;
  if (shape > 0.0) land = mix(shape, 0.09 * inland + 0.35 * inland * inland * inland, s.lowlands);
  // Mountains: belts where plates meet (`planetBelt`). The belt's uplift is only how high its ground can
  // reach; under it massifs carved by erosion's gullies into ridges and spurs stand over their
  // valleys. Elsewhere old hills worn low.
  // A belt thickens the crust under it, raising the land a little.
  vec3 uphill;
  vec2 belt = planetBelt(p, so, s.size, uphill);
  vec3 mountains = vec3(0.06 * belt.y);  // in full, and as the footprints show them
  if (belt.x > 0.02) {
    vec3 n = normalize(p.hi + p.lo);
    // Crests ~5..8 km on a young belt. The massifs' flanks fall straight from their crests, and gullies from ~9 km
    // apart down to ~600 m run down them, side valleys joining the coarser ones at an angle pointing down.
    float top = 0.585 * belt.x;
    vec3 slope, flank;
    vec3 massif = planetMassifs(p, so, n, vec3(0.0, foot), slope, flank);
    vec3 grad = top * (60.0 * uphill + slope);
    // Along a crest, where the gullies of both its sides end: summits and the saddles between them.
    vec3 peaks = vec3(0.0);
    for (int i = 0; i < 3; ++i) {
      float freq = 1100.0 * exp2(float(i));
      float k = 1.0 - 2.4 * abs(beltNoise(p, freq, so + 75.0 + float(i), 3210u + uint(i)));
      peaks += 0.12 * exp2(-float(i)) * k * (1.0 - smoothstep(0.1, 0.3, vec3(0.0, foot) * freq));
    }
    // They rise from nothing at the belt's edge, so no cliff runs along it.
    float edge = smoothstep(0.02, 0.07, belt.x);
    mountains += edge * (top * (massif + peaks * (1.0 - flank))
                         + planetErosion(p, so, n, grad, flank, 700.0, 0.2 * top, 5, vec3(0.0, foot)));
  }
  float oldHills = 0.1 * planetRidgedAt(p, qf * 3.0, so * 3.0 + 80.0, 6) * (1.0 - belt.x);
  vec3 lands = land + (mountains + oldHills) * smoothstep(-0.02, 0.12, shape) + 0.12 * belt.x;
  // The highest summits ease toward the top of the range rather than flattening at it.
  lands = mix(lands, 0.85 + 0.15 * tanh((lands - 0.85) / 0.15), step(0.85, lands));
  // Maria: broad basins, lowered and smoothed (lava filled them and the craters in them).
  float mare = 0.0;
  if (s.maria > 0.0) {
    float b = planetFbmAt(p, qf * 0.7, so * 0.7 + 150.0, 0.6 * warp, 4, 0.5);
    // From a sixth of the surface (maria 0) to a third and more (maria 1), as fbm spreads.
    float edge = 0.6 - 0.1 * s.maria;
    mare = smoothstep(edge, edge + 0.03, b);
    lands = mix(lands, vec3(0.04 + 0.05 * (c - 0.5)), mare);
  }
  // Craters at two scales; the maria hold only the small, younger ones.
  if (s.craters > 0.0) {
    lands += s.craters * (0.9 * (1.0 - mare) * planetCratersAt(p, 6.0, so, 1.3)
                          + 0.6 * planetCratersAt(p, 17.0, so, 7.7));
  }
  vec3 h = 0.5 + 0.5 * clamp(lands * mix(vec3(1.5), vec3(1.0), step(0.0, lands)), -1.0, 1.0);
  coarser = h.yz - h.x;
  float variation = planetFbmAt(p, qf * 2.6, so * 2.6 + 90.0, warp, 5, 0.55);
  // The maria's mark on the ground's shade, below every variation.
  variation = mix(variation, 0.15 * variation, mare);
  return vec2(h.x, variation);
}

// The terrain's height with its volcanoes' cones (as baked): x the height, y the distance to a vent's
// lava (include/volcano), z the variation.
// `coarser`: how much higher it is as a mesh of each of the footprints `foot` (radians) shows its mountains.
vec3 planetBaseHeight(PlanetPoint p, PlanetSurface s, vec2 foot, out vec2 coarser) {
  vec3 so = planetSeedOffset(s.seed);
  vec2 t = planetTerrain(p, so, s, foot, coarser);
  vec3 o = vec3(t.x, 1e9, t.y);
  if (s.volcanoes > 0.0) {
    vec2 v = volcanoField(p.hi, p.lo, s.seed, s.volcanoes);
    o.x = min(1.0, o.x + v.x);
    o.y = v.y;
  }
  return o;
}

vec3 planetBaseHeight(PlanetPoint p, PlanetSurface s) {
  vec2 none;
  return planetBaseHeight(p, s, vec2(0.0), none);
}

vec3 planetBaseHeight(vec3 p, PlanetSurface s) {
  return planetBaseHeight(planetPoint(p), s);
}

// The terrain geometry's relief as a share of the far body's (whose slopes exaggerate the ground so it
// reads from space): mountains at a lifelike height.
const float kPlanetTerrainRelief = 0.25;

// The relief the light is turned by, as a share of the far body's full exaggeration, for the eye's height over
// the ground (planet radii): all of it from orbit, so the ground's forms read from space, coming down to the
// terrain's own (`kPlanetTerrainRelief`) close to the ground, where its slopes are seen as they stand. The far
// body and the terrain's mesh shade by it alike, so the two agree wherever the terrain takes over.
float planetReliefShare(float altitude) {
  return mix(kPlanetTerrainRelief, 1.0, smoothstep(0.02, 0.3, altitude));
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
// The octaves before a band's first that a band not `exact` evaluates for the slope and crests its own follow
// (the coarser ones' left out of them).
const int kPlanetBandLead = 1;
// The finest detail octave's frequency evaluated.
const float kPlanetDetailMaxFreq = 2.0e6;

// The detail octaves' frequency ratio, the table's (`kPlanetDetailFreq`).
const float kPlanetDetailStep = 2.07;

// A frequency of the ground's detail (cycles a radian on an Earth) on a world of `size` Earth radii: the same
// size in metres on every world (hills, dunes and rocks are as large on a small world as on a large one),
// rounded to 12 significant bits (so its product with a point's high part stays exact, `planetLattice`): the
// low 12 of a float's 24 dropped.
float planetSized(float freq, float size) {
  return uintBitsToFloat((floatBitsToUint(freq * size) + 0x800u) & 0xfffff000u);
}

// The detail's first octave on a world of `size` Earth radii (`kPlanetDetailFreq`'s index, below 0 coarser
// than its first): the coarsest whose frequency there is no coarser than about the table's first's over the
// sphere, so the detail starts just finer than the bake's relief on every world.
int planetDetailFirstOctave(float size) {
  return int(ceil(log(1.45 / size) / log(kPlanetDetailStep) - 1.0 + 1e-4));
}

// Detail octave `j`'s frequency (`planetDetailFirstOctave`) on a world of `size` Earth radii: the table's,
// continued past its ends at its ratio.
float planetDetailOctaveFreq(int j, float size) {
  int k = clamp(j, 0, kPlanetDetailOctaves - 1);
  float freq = kPlanetDetailFreq[k];
  if (j != k) freq *= pow(kPlanetDetailStep, float(j - k));
  return planetSized(freq, size);
}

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
// Sand seas (ergs) and their dunes, after real dune fields. Wind from one way builds transverse ridges across it,
// each a long gentle slope up the wind and a slip face down it at sand's angle of repose (~32 degrees);
// where sand is scarce they break into barchans, crescents whose horns reach downwind. Winds from two ways
// build linear dunes along their mean. Great dunes (draa) carry smaller ones on their backs. Sand gathers
// on low ground and buries its finer relief.
const float kDraaFreq = 4000.0;     // the great dunes' spacing: ~1.6 km on an Earth
const float kDraaHeight = 0.0026;   // ~50 m high on an Earth
const float kDraaSlip = 0.3;        // the share of a great dune's wavelength its lee takes: rounded backs
const float kDuneFreq = 42000.0;    // the dunes' spacing: ~150 m
const float kDuneHeight = 0.0006;   // ~12 m high
const float kDuneSlip = 0.13;       // the tallest dunes' lee's share: ~32 degrees

// The wind that builds a world's dunes at `n` (unit; the world turns about y): xyz its way (unit, along the
// surface), w how much it turns through the year (0 steady, 1 from every side). Trade winds blow west and
// toward the equator below about 30 degrees, westerlies above, both turned by the regions' relief; the wind
// is most variable where the belts meet.
vec4 planetWind(vec3 n, vec3 so) {
  vec3 east = cross(vec3(0.0, 1.0, 0.0), n);
  float el = length(east);
  east = el > 1e-4 ? east / el : normalize(cross(n, vec3(0.0, 0.0, 1.0)));
  vec3 north = cross(n, east);
  float hemi = n.y < 0.0 ? -1.0 : 1.0;
  float belt = smoothstep(0.42, 0.62, abs(asin(clamp(n.y, -1.0, 1.0))));
  vec3 w = mix(-east - 0.5 * hemi * north, east + 0.3 * hemi * north, belt);
  float steady = length(w) / mix(1.118, 1.044, belt);
  float turn = 1.2 * gradNoise(n * 3.0 + so + 900.0, 4200u);
  w = normalize(w);
  w = w * cos(turn) + cross(n, w) * sin(turn);
  float shift = smoothstep(0.0, 0.7, gradNoise(n * 5.0 + so + 910.0, 4201u));
  return vec4(w, clamp(max(1.0 - steady, shift), 0.0, 1.0));
}

// How much sand covers the ground at `p` (unit), `h` its height (0..1): none on a world without dunes, else
// on its plains below the uplands, in seas of sand a few hundred kilometres across, more of them the more sand
// it has.
float planetErg(vec3 p, float h, vec3 so, PlanetSurface s) {
  if (s.dunes <= 0.0) return 0.0;
  float low = 1.0 - smoothstep(0.7, 0.8, h);
  float sea = gradNoise(p * 9.0 + so + 950.0, 4210u);
  return low * smoothstep(0.35 - 0.7 * s.dunes, 0.65 - 0.7 * s.dunes, sea);
}

// How much of the ground at `p` (over the unit sphere) on ground of height `h` its sand seas bury, 0..1: no
// plants hold on their moving dunes.
float planetSandCover(vec3 p, float h, PlanetSurface s) {
  return smoothstep(0.15, 0.5, planetErg(p, h, planetSeedOffset(s.seed), s));
}

// A dune's cross-section at `t` (0..1 along the wind through one wavelength): bare ground between dunes for
// the first `corridor` of it, then the stoss slope, steepest halfway up and rounding over toward the brink, then
// the slip face down to the next corridor over the last `slip`. x its height (0..1), y its slope along `t`.
vec2 duneProfile(float t, float corridor, float slip) {
  if (t < corridor) return vec2(0.0);
  float rise = 1.0 - slip - corridor;
  if (t < 1.0 - slip) {
    float x = (t - corridor) / rise;
    return vec2(x * x * (2.4 - 1.4 * x), x * (4.8 - 4.2 * x) / rise);
  }
  return vec2((1.0 - t) / slip, -1.0 / slip);
}

// One scale of dunes at `p` (`n` its direction), built by `wind` (`planetWind`) from `supply` of sand (0..1):
// x their height (0..`height`), yzw its gradient. `freq` sets their spacing (cycles a radian), `slip` the
// share of a wavelength the tallest dunes' slip faces take (lower dunes' less: each at sand's angle of repose).
// Each dune's crest rises and falls along its length in crescents that bow downwind (the lower parts move
// faster), and the dunes' spacing wanders; where sand is scarce only the crescents' middles stand (barchans).
vec4 planetDuneLayer(PlanetPoint p, vec3 n, vec4 wind, float supply, float freq, float height, float slip,
                     vec3 so, uint salt) {
  vec3 w = wind.xyz;
  vec3 across = cross(n, w);
  // One kind or the other, changing over a short way (both at once would cross-hatch).
  float linear = smoothstep(0.5, 0.58, wind.w);
  // The crests' rise and fall along their length, and the spacing's wander.
  vec3 cell, place;
  planetLattice(p, 0.6 * freq, so + 37.0, cell, place);
  vec4 e = gradNoiseDAt(cell, place, salt + 1u);
  planetLattice(p, 0.15 * freq, so + 41.0, cell, place);
  vec4 q = gradNoiseDAt(cell, place, salt + 3u);
  float u = clamp(0.9 * e.x + 0.1 + 0.8 * supply, 0.0, 1.0);
  float hump = u * u * (3.0 - 2.0 * u);
  vec3 humpGrad = 6.0 * u * (1.0 - u) * 0.9 * 0.6 * freq * e.yzw;
  float corridor = mix(0.4, 0.1, supply);
  vec4 d = vec4(0.0);
  if (linear < 1.0) {
    // Transverse ridges: the stripes' phase rises downwind.
    vec2 st = planetStripes(p, freq, 3.0, so, w, salt);
    float whole = smoothstep(0.3, 0.9, length(st));
    float t = fract(atan(st.y, st.x) / 6.2831853 - 0.25 * (1.0 - hump) - 0.4 * q.x);
    vec3 tGrad = freq * w + 0.25 * humpGrad - 0.4 * 0.15 * freq * q.yzw;
    vec2 y = duneProfile(t, corridor, max(hump * slip, 0.02));
    float a = height * whole;
    d += (1.0 - linear) * a * vec4(hump * y.x, hump * y.y * tGrad + y.x * humpGrad);
  }
  if (linear > 0.0) {
    // Linear dunes: sharp-crested ridges along the wind, their flanks alike, rising and falling along it.
    vec2 sl = planetStripes(p, 0.7 * freq, 3.0, so + 61.0, across, salt + 2u);
    float whole = smoothstep(0.3, 0.9, length(sl));
    float t = fract(atan(sl.y, sl.x) / 6.2831853 - 0.4 * q.x);
    vec3 tGrad = 0.7 * freq * across - 0.4 * 0.15 * freq * q.yzw;
    float v = 2.0 * t - 1.0;
    float r = sqrt(v * v + 0.02);
    float a = 1.3 * height * whole;
    d += linear * a * vec4(hump * (1.0 - r), hump * (-2.0 * v / r) * tGrad + (1.0 - r) * humpGrad);
  }
  return d;
}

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
  // (A world of worn continents has its mountains lower.)
  float high = smoothstep(0.5, mix(0.8, 0.65, s.lowlands), h);
  // Mountains are broken country wherever they stand.
  float rough = mix(0.35 * mix(0.3, 1.2, region), mix(0.8, 1.2, region), high);
  // Below a couple of hundred metres the ground is not as rough as above (soil and scree smooth it): each
  // octave from `kPlanetSmoothFrom` on falls off faster than the last, most on low, smooth country.
  float smoothing = mix(0.55, 0.85, max(high, smoothstep(0.3, 0.9, region)));
  float erg = planetErg(p, h, so, s);
  // The octaves counted from the world's first (`planetDetailFirstOctave`): octave `j0 + i`.
  int j0 = planetDetailFirstOctave(s.size);
  // Octaves the coarse footprint shows whole add nothing to the band. With nothing in the footprint `foot`
  // of the first octave it does not show whole (and no craters), there is no band.
  int first = 0;
  while (first + 1 < kPlanetDetailOctaves
         && detailFade(coarseFoot, planetDetailOctaveFreq(j0 + first + 1, s.size)) >= 1.0) {
    ++first;
  }
  int next = min(first + 1, kPlanetDetailOctaves - 1);
  if (first > 0 && s.craters <= 0.0 && erg <= 0.0
      && detailFade(foot, planetDetailOctaveFreq(j0 + next, s.size)) <= 0.0) {
    return vec4(0.0);
  }
  vec4 a = vec4(0.0), prev = vec4(1.0, 0.0, 0.0, 0.0);
  // Erosion's mark: each octave less where the coarser ones already slope (in the ground's true slope,
  // the geometry's relief), so flanks smooth out while crests and flats keep their roughness. That slope is
  // every coarser octave's whole (`slopeSum`), whatever the footprints: so each octave is the same in every
  // band it is part of, and a patch's ground less its band is its parent's ground exactly. A band not
  // `exact` (a pixel's, which only turns the light) starts that slope `kPlanetBandLead` octaves before its own.
  float slopeScale = kPlanetErosionRelief * rough;
  vec3 slopeSum = vec3(0.0);
  for (int i = exact ? 0 : max(first - kPlanetBandLead, 0); i < kPlanetDetailOctaves; ++i) {
    // The same octave (in metres, and its noise) on every world.
    int j = j0 + i;
    float freq = planetDetailOctaveFreq(j, s.size);
    // As fine as an Earth's finest, no finer over the sphere than a direction places (`kPlanetDetailMaxFreq`).
    if (freq > kPlanetDetailMaxFreq * min(s.size, 1.0)) break;
    float fade = detailFade(foot, freq);
    if (fade <= 0.0) break;
    // The octaves the coarse footprint shows still set the crests and slope the finer ones follow.
    fade = max(fade - detailFade(coarseFoot, freq), 0.0);
    // Each octave's place moved along the slope the coarser ones built (a share of its own wavelength): its
    // ridges bend round the coarser ground, as valleys wind between hills.
    vec3 warp = slopeSum * (slopeScale * kPlanetSelfWarp / freq);
    vec3 cell, place;
    planetLattice(PlanetPoint(pp.hi, pp.lo + warp), freq, so, cell, place);
    vec4 g = gradNoiseDAt(cell, place, j >= 0 ? salt + uint(j) : salt + 100u + uint(-j));
    // The ridge (1 - |g|)^2 and its gradient.
    float ridge = 1.0 - abs(g.x);
    vec4 n = vec4(ridge * ridge, -2.0 * ridge * sign(g.x) * freq * g.yzw);
    vec4 weighted = vec4(n.x * prev.x, n.yzw * prev.x + n.x * prev.yzw);
    float slope2 = dot(slopeSum, slopeSum) * slopeScale * slopeScale;
    // Its height in metres an Earth's (`h` is a share of the radius).
    float amp = kPlanetDetailAmp * pow(kPlanetDetailGain, float(j))
              * pow(smoothing, max(float(j - kPlanetSmoothFrom), 0.0)) / (1.0 + kPlanetErosion * slope2) / s.size;
    // Sand buries the ground's relief finer than a couple of kilometres.
    amp *= 1.0 - 0.9 * erg * smoothstep(2000.0, 8000.0, freq / s.size);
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
  // The sand seas' dunes, each scale where the footprint shows it and the coarse footprint does not.
  if (erg > 0.0) {
    vec3 n = normalize(p);
    vec4 wind = planetWind(n, so);
    float supply = erg * s.dunes;
    // Each as large in metres as an Earth's.
    float draa = planetSized(kDraaFreq, s.size), dune = planetSized(kDuneFreq, s.size);
    float fd = max(detailFade(foot, 2.0 * draa) - detailFade(coarseFoot, 2.0 * draa), 0.0);
    if (fd > 0.0) {
      a += fd * erg
         * planetDuneLayer(pp, n, wind, supply, draa, kDraaHeight / s.size, kDraaSlip, so + 500.0, 4300u);
    }
    fd = max(detailFade(foot, 2.0 * dune) - detailFade(coarseFoot, 2.0 * dune), 0.0);
    if (fd > 0.0) {
      a += fd * erg
         * planetDuneLayer(pp, n, wind, supply, dune, kDuneHeight / s.size, kDuneSlip, so + 520.0, 4310u);
    }
  }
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

// -- Lava's ground -----------------------------------------------------------------------------------------
const float kLavaWall = 0.0012;   // a caldera's wall, from its lake to the ground round it (radians: 8 km on an Earth)
const float kLavaBank = 0.0004;   // a fissure's banks
const float kLavaDeep = 0.0015;   // how far a caldera's lake lies under the ground it sank in (`h`: 110 m on an Earth)
const float kLavaSunk = 0.0002;   // and a fissure's lava

// The lava round `p` with its lake's level: under the lowest of the ground at the caldera's middle and on four sides of
// its walls, so none of it stands over the ground round it, and never below the seas.
LavaPlace planetLava(PlanetPoint p, PlanetSurface s) {
  if (s.lava <= 0.0) return noLava();
  LavaPlace o = lavaPlace(p.hi + p.lo, lavaSeedOffset(s.seed), s.lava, s.seed, s.volcanoes);
  if (o.pool < kLavaWall) {
    float low = planetBaseHeight(o.centre, s).x;
    if (o.radius > 0.0) {
      vec3 across = normalize(cross(o.centre, abs(o.centre.y) > 0.9 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0)));
      vec3 along = cross(o.centre, across);
      for (int i = 0; i < 4; ++i) {
        vec3 side = (i < 2 ? across : along) * ((i & 1) == 0 ? o.radius : -o.radius);
        low = min(low, planetBaseHeight(normalize(o.centre + side), s).x);
      }
    }
    o.level = s.ocean > 0.0 ? max(low - kLavaDeep, 0.5) : low - kLavaDeep;
  }
  return o;
}

// The ground `h`, of height `base` without its detail, as the lava `at` it lays it: smooth and a little sunk along
// a flow, level over a caldera's lake with walls round it. The last step of a height, after its detail.
float lavaGround(float h, float base, LavaPlace at) {
  if (at.flow < kLavaBank) {
    float within = 1.0 - smoothstep(-0.5 * kLavaBank, kLavaBank, at.flow);
    h = mix(h, base - kLavaSunk, within);
  }
  if (at.pool < kLavaWall) h = mix(at.level, h, smoothstep(0.0, kLavaWall, at.pool));
  return h;
}

// The surface's height at `p` (unit) for a footprint of `foot` radians: the terrain with its volcanoes,
// its detail and its lava's ground.
float planetHeight(vec3 p, float foot, PlanetSurface s) {
  float h = planetBaseHeight(p, s).x;
  return lavaGround(h + planetDetail(p, h, foot, s), h, planetLava(planetPoint(p), s));
}

#endif
