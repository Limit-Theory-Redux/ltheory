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
// sine hashes lose their precision.
float planetCratersFine(vec3 p, uint salt) {
  vec3 f = floor(p);
  float h = 0.0;
  for (int x = -1; x <= 1; ++x)
  for (int y = -1; y <= 1; ++y)
  for (int z = -1; z <= 1; ++z) {
    vec3 c = f + vec3(float(x), float(y), float(z));
    vec3 r = cellHash(c, salt);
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

// The level below which `share` of a roughly normal field lies: where the sea's level sits for its
// share, or a cover's edge.
float planetSeaLevel(float share) {
  share = clamp(share, 0.001, 0.999);
  return 0.5 + 0.085 * log(share / (1.0 - share));
}

// The terrain at `p` (unit), `so` its seed's offset: x its height, y its variation (moisture and rock).
vec2 planetTerrain(vec3 p, vec3 so, PlanetSurface s) {
  vec3 q = p * 1.7 + so;
  // Continents: a domain-warped field, broad basins and steep shelves.
  vec3 warp = vec3(planetFbm(q + 1.7, 3, 0.5), planetFbm(q + 9.2, 3, 0.5), planetFbm(q + 23.1, 3, 0.5)) - 0.5;
  float c = planetFbm(q + 1.6 * warp, 7, 0.52);
  float level = s.ocean > 0.0 ? planetSeaLevel(s.ocean) : 0.2;
  float land = (c - level) / max(0.05, 0.8 - level);
  // Mountains: ridged chains along the boundaries of low-frequency plates, on land.
  float plates = 1.0 - abs(2.0 * planetFbm(q * 0.8 + 40.0 + 0.5 * warp, 3, 0.5) - 1.0);
  float belt = smoothstep(0.6, 0.95, plates);
  float mountains = planetRidged(q * 3.0 + 70.0, 6) * (0.25 + 0.75 * belt);
  land += mountains * 0.55 * smoothstep(-0.02, 0.12, land);
  // Maria: broad basins, lowered and smoothed (lava filled them and the craters in them).
  float mare = 0.0;
  if (s.maria > 0.0) {
    float b = planetFbm(q * 0.7 + 150.0 + 0.6 * warp, 4, 0.5);
    // From a sixth of the surface (maria 0) to a third and more (maria 1), as fbm spreads.
    float edge = 0.6 - 0.1 * s.maria;
    mare = smoothstep(edge, edge + 0.03, b);
    land = mix(land, 0.04 + 0.05 * (c - 0.5), mare);
  }
  // Craters at two scales; the maria hold only the small, younger ones.
  if (s.craters > 0.0) {
    land += s.craters * (0.9 * (1.0 - mare) * planetCraters(p * 6.0 + so, 1.3)
                         + 0.6 * planetCraters(p * 17.0 + so, 7.7));
  }
  float h = land >= 0.0 ? 0.5 + 0.5 * clamp(land, 0.0, 1.0) : 0.5 - 0.5 * clamp(-land * 1.5, 0.0, 1.0);
  float variation = planetFbm(q * 2.6 + 90.0 + warp, 5, 0.55);
  // The maria's mark on the ground's shade, below every variation.
  variation = mix(variation, 0.15 * variation, mare);
  return vec2(h, variation);
}

// The terrain's height with its volcanoes' cones (as baked): x the height, y the distance to a vent's
// lava (include/volcano), z the variation.
vec3 planetBaseHeight(vec3 p, PlanetSurface s) {
  vec3 so = planetSeedOffset(s.seed);
  vec2 t = planetTerrain(p, so, s);
  vec3 o = vec3(t.x, 1e9, t.y);
  if (s.volcanoes > 0.0) {
    vec2 v = volcanoField(p, s.seed, s.volcanoes);
    o.x = min(1.0, o.x + v.x);
    o.y = v.y;
  }
  return o;
}

// The finest detail octave's frequency (over the unit sphere): a few times the step of a unit direction
// in 32 bits, so every octave evaluated still has the precision to be smooth.
const float kPlanetDetailMaxFreq = 2.0e6;
// The detail's octaves past the bake's finest (the mountains' 208 and the craters' 17 a radian).
const int kPlanetDetailOctaves = 14;
const float kPlanetDetailFirstFreq = 440.0;

// The terrain's detail at `p` (unit), on ground of height `h`, for a footprint of `foot` radians: the
// relief finer than the bake, in the same units as `h`, about 0 on average. Rough ridges everywhere on
// land, rougher high up; under the sea none (it is never seen). Each octave fades out as its wavelength
// nears the footprint; none is evaluated past `kPlanetDetailMaxFreq`.
// The mean of a detail octave's ridge, (1 - |gradNoise|)^2, alone (the first) and weighted by the crest
// beneath it (each further one): subtracted, each octave averages 0, so the detail roughens the ground
// without lifting it, and fading it in or out leaves the ground's mean where it was.
const float kPlanetRidgeMeanFirst = 0.602;
const float kPlanetRidgeMean = 0.458;

float planetDetail(vec3 p, float h, float foot, PlanetSurface s) {
  float onLand = smoothstep(0.495, 0.505, h);
  if (onLand <= 0.0) return 0.0;
  uint salt = uint(s.seed * 65535.0) + 900u;
  vec3 so = planetSeedOffset(s.seed);
  // Continuing the mountains' series: each octave half the last's height at about twice its frequency
  // (constant slopes at every scale), crests weighted by the crest beneath them.
  // Plains on low ground, rougher land higher up, and across both regions of smooth and of broken
  // country, a few hundred kilometres across on an Earth-sized world.
  float region = smoothstep(-0.35, 0.45, gradNoise(p * 24.0 + so, salt + 60u));
  float rough = (0.2 + 0.8 * smoothstep(0.5, 0.8, h)) * mix(0.25, 1.15, region);
  float a = 0.0, prev = 1.0;
  float freq = kPlanetDetailFirstFreq, amp = 0.012;
  for (int i = 0; i < kPlanetDetailOctaves; ++i) {
    if (freq > kPlanetDetailMaxFreq) break;
    float fade = detailFade(foot, freq);
    if (fade <= 0.0) break;
    float n = 1.0 - abs(gradNoise(p * freq + so, salt + uint(i)));
    n *= n;
    a += fade * amp * (n * prev - (i == 0 ? kPlanetRidgeMeanFirst : kPlanetRidgeMean));
    prev = mix(1.0, n, 0.6);
    freq *= 2.07;
    amp *= 0.5;
  }
  a *= rough;
  // Smaller craters, each scale three times the last's frequency and a little shallower relative to its
  // size (as real crater counts: many more small ones).
  if (s.craters > 0.0) {
    float cf = 51.0, ca = 0.6 * 17.0 / 51.0;
    for (int i = 0; i < 5; ++i) {
      if (cf > kPlanetDetailMaxFreq) break;
      float fade = detailFade(foot, cf * 4.0);
      if (fade <= 0.0) break;
      a += fade * s.craters * ca * planetCratersFine(p * cf + so, salt + 40u + uint(i));
      cf *= 3.0;
      ca *= 0.3;
    }
  }
  return a * onLand;
}

// The surface's height at `p` (unit) for a footprint of `foot` radians: the terrain with its volcanoes,
// and its detail.
float planetHeight(vec3 p, float foot, PlanetSurface s) {
  float h = planetBaseHeight(p, s).x;
  return h + planetDetail(p, h, foot, s);
}

#endif
