#ifndef include_planet_ground
#define include_planet_ground

#include planet_detail
#include planet_height

/* -- The ground close up ---------------------------------------------------------
   What a terrain world's ground is made of where it is seen from near it (its terrain's mesh, down to a
   walker's feet): bare rock on steep ground, soil on gentler ground and plants over it where the world
   has plants (below a tree line), sand along the shore. Each has its own detail from metres down to
   centimetres, in its colour and in the light it turns, at real sizes (metres: the planet's radius in
   metres sets the frequencies). Every octave fades out with the pixel's footprint (`detailFade`), as the
   terrain's own detail does, so a distant pixel pays for none of it.

   Positions come as a `PlanetPoint` (a patch's centre and the offset from it) and the lattice wraps its
   cells every `kGroundPeriod` (exactly), so centimetres hold on a world of any size.
---------------------------------------------------------------------------------- */

// The lattice's period (cells): below a float's whole numbers, so a cell and the place in it stay exact.
const float kGroundPeriod = 65536.0;

// The lattice cell (wrapped every `kGroundPeriod`) and the place within it (0..1) of `p * freq`, for any
// frequency. The frequency's top bits times the point's 12 are exact and wrap exactly; the rest of its
// product with the patch's centre is constant over the patch (its rounding shifts the whole field alike).
void groundLattice(PlanetPoint p, float freq, out vec3 cell, out vec3 place) {
  float unit = exp2(floor(log2(freq)) - 10.0);
  float top = round(freq / unit) * unit;
  vec3 x = p.hi * top;
  x -= kGroundPeriod * floor(x / kGroundPeriod);
  vec3 c = floor(x);
  vec3 k = p.hi * (freq - top);
  vec3 kc = floor(k);
  vec3 f = planetFraction(x - c) + planetFraction(k - kc) + p.lo * freq;
  vec3 carry = floor(f);
  cell = mod(c + mod(kc, kGroundPeriod) + carry, kGroundPeriod);
  place = f - carry;
}

#ifdef PLANET_GROUND_VOLUME
// With PLANET_GROUND_VOLUME defined the noise is read from its volume (gen/ground_noise, baked by
// `GroundNoise`): the same noise, one filtered read in place of its lattice's eight corners. Each salt
// reads it from its own whole-cell offset; the read's level of detail follows the pixel's footprint. The shader
// that defines it declares `uniform sampler3D groundVolume` in its #group 3 before including this (the
// preprocessor records #group declarations whatever the #ifdefs say, so the declaration stays out of the #ifdef).

const float kGroundVolumeCells = 16.0; // lattice cells a side (the volume repeats)
const float kGroundVolumeTexels = 4.0; // texels a cell

vec4 groundVolumeAt(vec3 cell, vec3 place, float footCells, uint salt) {
  vec3 offset = floor(fract(float(salt) * vec3(0.7548777, 0.5698403, 0.3247180)) * kGroundVolumeCells);
  vec3 q = mod(cell + offset, kGroundVolumeCells) + place;
  float lod = log2(max(kGroundVolumeTexels * footCells, 1.0));
  return textureLod(groundVolume, q / kGroundVolumeCells, lod);
}
#endif

// Gradient noise of wavelength `metres` at `p`: x its value (about -1..1), yzw its gradient over the unit
// sphere (per radian); faded out by the footprint `foot` (radians), nothing evaluated once it is gone.
vec4 groundNoise(PlanetPoint p, float metres, float radiusM, float foot, uint salt) {
  float freq = radiusM / metres;
  float fade = detailFade(foot, freq);
  if (fade <= 0.0) return vec4(0.0);
  vec3 cell, place;
  groundLattice(p, freq, cell, place);
#ifdef PLANET_GROUND_VOLUME
  vec4 g = groundVolumeAt(cell, place, foot * freq, salt);
#else
  vec4 g = gradNoiseDAt(cell, place, salt);
#endif
  return fade * vec4(g.x, g.yzw * freq);
}

// Gradient noise of wavelength `metres` at `p`, its value alone (about -1..1), faded out by the footprint `foot` as
// `groundNoise`: from the lattice in every shader. For what more than one of them has to find in the same place, as
// the volume holds a pattern of its own.
float placeNoiseValue(PlanetPoint p, float metres, float radiusM, float foot, uint salt) {
  float freq = radiusM / metres;
  float fade = detailFade(foot, freq);
  if (fade <= 0.0) return 0.0;
  vec3 cell, place;
  groundLattice(p, freq, cell, place);
  return fade * gradNoiseAt(cell, place, salt);
}

// The same from the volume, where the shader has it: for detail no other shader looks for.
float groundNoiseValue(PlanetPoint p, float metres, float radiusM, float foot, uint salt) {
#ifdef PLANET_GROUND_VOLUME
  float freq = radiusM / metres;
  float fade = detailFade(foot, freq);
  if (fade <= 0.0) return 0.0;
  vec3 cell, place;
  groundLattice(p, freq, cell, place);
  return fade * groundVolumeAt(cell, place, foot * freq, salt).x;
#else
  return placeNoiseValue(p, metres, radiusM, foot, salt);
#endif
}

// What the ground is made of at a point (shares, summing to 1): bare rock where it is steep (its edge broken
// up), sand along the shore, plants below the tree line where the world has plants (with bare patches), soil
// elsewhere. Of the ground's height `h` (0.5 the sea's level), its rise over its run `steep`, its broad
// patches `patchy` (about -1..1) and its finest `rough` (about -1..1).
struct GroundLayers {
  float rock;
  float shore;
  float plants;
  float soil;
};

// The snow line (a height, include/planet_height: 0.5 the sea's level) at the latitude whose sine is `y`, on a
// world whose polar caps reach `ice` far: on an Earth ~4.7 km at the equator, ~3 km at 45 degrees, ~1.5 km at
// 60, near the sea's level toward the poles; lower on a colder world.
float groundSnowLine(float y, float ice) {
  return 0.5 + 0.5 * mix(0.55, 0.2, ice) * pow(max(1.0 - y * y, 0.0), 0.75);
}

// Plants thin out above the tree line, a few hundred metres to a kilometre below the snow line (`snowLine`),
// and alpine meadows end short of it: bare ground and rock above.
GroundLayers groundLayers(float h, float steep, float patchy, float rough, float plants, float snowLine) {
  GroundLayers l;
  float plantTop = snowLine - 0.035;
  l.rock = smoothstep(0.55, 0.95, steep + 0.25 * patchy + 0.1 * rough)
         + smoothstep(plantTop - 0.01, snowLine, h + 0.01 * patchy) * 0.5;
  l.rock = min(l.rock, 1.0);
  l.shore = (1.0 - smoothstep(0.5005, 0.503 + 0.0012 * patchy, h)) * (1.0 - l.rock);
  l.plants = plants * (1.0 - l.rock) * (1.0 - l.shore)
           * (1.0 - smoothstep(plantTop - 0.03, plantTop, h + 0.012 * patchy))
           * smoothstep(-0.55, -0.1, patchy + 0.3 * rough);
  l.soil = max(1.0 - l.rock - l.shore - l.plants, 0.0);
  return l;
}

// The ground at a point: its colour, and the slope its detail adds (rise over run, a vector over the
// sphere's tangent plane, in the planet's frame).
struct PlanetGround {
  vec3 albedo;
  vec3 slope;
  float bump;   // how far its detail stands over its mean there (metres)
  float rough;  // its roughness length (metres), which snow has to bury
  GroundLayers layers;
  vec2 broad;   // its broad patches' noise (about -1..1): tens of metres wide, and metres
  float tone;   // what a dried lake's crust on it is brighter or darker by (1 without)
};

// The ground at `p` (direction `n0`), of height `h` (include/planet_height: 0.5 the sea's level), whose
// shape (mesh and detail) rises `steep` over its run, seen at the footprint `foot` (radians) on a world
// `radiusM` metres in radius. Its colours: the palette's (`high` highlands and soil, `peak` rock) and its
// plants' (`plant`), as much as `plants` (0..1) covers, up to the tree line below the snow line of a world whose
// polar caps reach `ice` far.
PlanetGround planetGround(PlanetPoint p, vec3 n0, float h, float steep, float foot, float radiusM, vec3 high,
                          vec3 peak, vec3 plant, float plants, float ice, float seed) {
  uint salt = uint(seed * 65535.0) + 1200u;
  // Broad patches (tens of metres) and the detail's octaves, each a quarter of the last's wavelength.
  vec4 m0 = groundNoise(p, 40.0, radiusM, foot, salt);
  vec4 m1 = groundNoise(p, 9.0, radiusM, foot, salt + 1u);
  vec4 d0 = groundNoise(p, 2.2, radiusM, foot, salt + 2u);
  vec4 d1 = groundNoise(p, 0.55, radiusM, foot, salt + 3u);
  vec4 d2 = groundNoise(p, 0.14, radiusM, foot, salt + 4u);
  vec4 d3 = groundNoise(p, 0.035, radiusM, foot, salt + 5u);
  vec4 d4 = groundNoise(p, 0.009, radiusM, foot, salt + 6u);
  float patchy = 0.6 * m0.x + 0.4 * m1.x;

  GroundLayers l = groundLayers(h, steep, patchy, d0.x, plants, groundSnowLine(n0.y, ice));
  float rock = l.rock, shore = l.shore, plants = l.plants, soil = l.soil;

  // Rock: grey-brown, cracked and blocky (ridged detail), about as rough at every scale from metres down, some 9
  // degrees a layer, as natural ground is (slopes hardly falling with scale: Hurst exponents of 0.5 to 0.95).
  float crack = 1.0 - abs(d1.x);
  vec3 rockColor = peak * (0.78 + 0.22 * d0.x + 0.16 * d1.x + 0.1 * d2.x) * mix(0.55, 1.0, crack * crack);
  vec3 rockSlope = (0.05 + 0.12 * sign(d0.x)) * d0.yzw / radiusM * 2.2 + 0.14 * sign(d1.x) * d1.yzw / radiusM * 0.55
                 + 0.12 * d2.yzw / radiusM * 0.14 + 0.08 * d3.yzw / radiusM * 0.035;
  // Soil: the highlands' colour, darker in hollows, clods and grains.
  vec3 soilColor = high * (0.86 + 0.14 * m1.x + 0.1 * d1.x + 0.08 * d3.x + 0.06 * d4.x);
  vec3 soilSlope = 0.06 * d0.yzw / radiusM * 2.2 + 0.05 * d1.yzw / radiusM * 0.55
                 + 0.05 * d2.yzw / radiusM * 0.14 + 0.06 * d3.yzw / radiusM * 0.035
                 + 0.05 * d4.yzw / radiusM * 0.009;
  // Plants: yellower and darker by turns, a dense tangle of fine detail.
  vec3 plantColor = plant * mix(vec3(0.85, 1.0, 0.95), vec3(1.25, 1.15, 0.75), 0.5 + 0.5 * m1.x)
                  * (0.78 + 0.12 * d1.x + 0.18 * d3.x + 0.14 * d4.x);
  vec3 plantSlope = 0.03 * d1.yzw / radiusM * 0.55 + 0.08 * d3.yzw / radiusM * 0.035
                  + 0.12 * d4.yzw / radiusM * 0.009;
  // Sand: pale, fine, rippled.
  vec3 sandColor = mix(high, vec3(0.62, 0.56, 0.44), 0.6) * (0.92 + 0.06 * m1.x + 0.04 * d4.x);
  vec3 sandSlope = 0.04 * d2.yzw / radiusM * 0.14 + 0.02 * d4.yzw / radiusM * 0.009;

  PlanetGround g;
  g.albedo = rock * rockColor + soil * soilColor + plants * plantColor + shore * sandColor;
  vec3 s = rock * rockSlope + soil * soilSlope + plants * plantSlope + shore * sandSlope;
  g.slope = s - n0 * dot(s, n0);
  g.bump = rock * (0.11 * d0.x + 0.26 * abs(d0.x) + 0.077 * abs(d1.x) + 0.017 * d2.x)
         + soil * (0.13 * d0.x + 0.027 * d1.x + 0.007 * d2.x) + plants * (0.016 * d1.x + 0.02 * d3.x)
         + shore * 0.006 * d2.x;
  g.rough = 0.04 * rock + 0.01 * soil + 0.03 * plants + 0.005 * shore;
  g.layers = l;
  g.broad = vec2(m0.x, m1.x);
  g.tone = 1.0;
  return g;
}

#endif
