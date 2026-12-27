#ifndef include_planet_climate
#define include_planet_climate

// A world's climate where it is shaded (`ClimateMap`, doc/script/climate.md), from its climate map's
// texel there (its mean at its sea's level and its seasons' harmonic, K; its rain, mm a year), and
// what grows, lies and floats on its ground and sea by it.

const float kLapse = 0.0065;   // K/m: how much colder the air is a metre higher
const float kMelt = 273.15;    // K

struct PlanetClimate {
  float mean;      // K: its mean through the year, at its height
  float now;       // K: at the season
  float warmest;   // K: its warmest season's
  float coldest;   // K: its coldest season's
  float rain;      // mm a year: of rain and snow
  float before;    // K: how far over its mean it was a quarter of a year ago
};

// The climate at `height` (m above its sea) from its map's texel, at `season` (0..1 of its year from
// its northern spring equinox).
PlanetClimate planetClimate(vec4 texel, float height, float season) {
  float a = 6.2831853 * season;
  float mean = texel.x - kLapse * max(height, 0.0);
  float swing = length(texel.yz);
  return PlanetClimate(mean, mean + texel.y * cos(a) - texel.z * sin(a), mean + swing, mean - swing,
                       max(texel.w, 0.0), texel.y * sin(a) + texel.z * cos(a));
}

// The share (0..1) of ground plants cover where its climate is `c`. Wet enough: its rain against the
// water warm ground can give back (Holdridge's life zones: the potential evapotranspiration 58.93 mm a
// year a degree of biotemperature, the mean through the year of the temperature between 0 and 30 C).
// Forest where the rain is past it, grass and shrubs down to a quarter of it, desert below an eighth.
// Warm enough: a warmest season past 10 C, the tree line (Koppen's polar climates, Korner 2012),
// tundra's sparse cover to 0 C. `jitter` (-1..1) breaks up their edges.
float plantCover(PlanetClimate c, float jitter) {
  float bio = 0.0;
  for (int i = 0; i < 6; i++) {
    float t = 0.5 * (c.warmest + c.coldest) + 0.5 * (c.warmest - c.coldest) * cos(1.0471976 * float(i));
    bio += clamp(t - kMelt, 0.0, 30.0);
  }
  float evaporation = 58.93 * bio / 6.0;
  float wet = smoothstep(0.1, 0.65, c.rain / max(evaporation, 1.0) * (1.0 + 0.3 * jitter));
  float warm = smoothstep(kMelt, kMelt + 10.0, c.warmest + 2.0 * jitter);
  return wet * mix(0.25, 1.0, warm) * smoothstep(kMelt - 2.0, kMelt + 2.0, c.warmest);
}

// Snow lying: how deep it is (metres) and its density (kg a cubic metre).
struct SnowPack {
  float depth;
  float dense;
};

const SnowPack kNoSnow = SnowPack(0.0, 100.0);
const float kSnowNew = 100.0;    // the density of snow as it falls
const float kSnowMelt = 3.0;     // mm of water a day it melts for each degree over freezing
const float kSnowDaily = 2.3;    // K: how far the days swing about a month's mean, which melts snow in a cold one too

// Snow's colour, as it falls and settled and thawing.
const vec3 kFreshSnow = vec3(0.86, 0.88, 0.91);
const vec3 kOldSnow = vec3(0.64, 0.655, 0.68);
// A country's under snow, seen from high up: shaded hollows, rock, shrubs and wind-scoured ground take much of the
// light that snow alone would send back. Between what satellites see of snowed-in mixed forest (0.39 of blue light)
// and of barren land (0.87: Moody et al. 2007).
const vec3 kSnowCountry = vec3(0.55, 0.585, 0.64);

vec3 snowColor(float dense) {
  return mix(kFreshSnow, kOldSnow, smoothstep(110.0, 330.0, dense));
}

// The snow lying on level land with climate `c`: what fell through the year up to now less what melted, month by month
// (a degree-day model), so it deepens through the winter, lingers in spring, and thins toward warmer ground. What is
// left over from every year piles up: an ice sheet's or a snowfield's firn. `jitter` (-1..1) breaks up its edges.
SnowPack snowPack(PlanetClimate c, float jitter) {
  if (c.coldest > kMelt + 9.0) return kNoSnow;
  float water = 0.0, gain = 0.0;  // mm of water
  float month = c.rain / 12.0;
  for (int i = 0; i < 12; ++i) {
    float back = 6.2831853 * (11.5 - float(i)) / 12.0;
    float t = c.mean + (c.now - c.mean) * cos(back) + c.before * sin(back) + 1.5 * jitter - kMelt;
    float change = month * (1.0 - smoothstep(-5.0, 7.0, t))
                 - 30.4 * kSnowMelt * kSnowDaily * log(1.0 + exp(min(t / kSnowDaily, 40.0)));
    gain += change;
    water = max(water + change, 0.0);
  }
  water += 20.0 * max(gain, 0.0);
  // It settles as it ages and thaws (176 kg a cubic metre in October to 318 in May: Niu and Yang 2007).
  float dense = mix(180.0, 320.0, smoothstep(-8.0, 3.0, c.now - kMelt));
  return SnowPack(min(water / dense, 6.0), dense);
}

// `pack` with `fresh` mm of water of new snow on it.
SnowPack snowOnto(SnowPack pack, float fresh) {
  float depth = pack.depth + fresh / kSnowNew;
  return depth > 0.0 ? SnowPack(depth, (pack.depth * pack.dense + fresh) / depth) : pack;
}

// The share of what falls that stays on ground rising `steep` over its run: all of it up to snow's angle of repose,
// less and less on steeper ground, but some on every wall (Sommer et al. 2015).
float snowHeld(float steep) {
  return mix(1.0, 0.07, smoothstep(0.7, 1.75, steep));
}

// The share of the ground under snow `depth` deep of density `dense`, where the ground's roughness length is `rough`
// (metres; 0.01 bare soil's): Niu and Yang 2007. Settled snow lies in patches where as much new snow covers all.
float snowCover(float depth, float dense, float rough) {
  return tanh(min(max(depth, 0.0) / (2.5 * rough * pow(dense / kSnowNew, 1.6)), 9.0));
}

// How far grass has withered to straw where its climate is `c` (0..1): in the cold half of its year.
float grassWithered(PlanetClimate c) {
  return 0.75 * (1.0 - smoothstep(kMelt - 3.0, kMelt + 7.0, c.now));
}

// Sea ice (0..1) with climate `c`: where its surface's water freezes, at -1.8 C (sea water's), now.
float seaIce(PlanetClimate c, float jitter) {
  return 1.0 - smoothstep(kMelt - 4.0, kMelt - 1.8, c.now + 1.5 * jitter);
}

// The ice (0..1) of lakes and rivers with climate `c`: their fresh water freezes at 0 C, at its own height and season.
float freshIce(PlanetClimate c, float jitter) {
  return 1.0 - smoothstep(kMelt - 2.2, kMelt, c.now + 1.5 * jitter);
}

// How much (0..1) of floating ice with climate `c` lies under snow: all of it where a couple of hundred millimetres
// a year fall, little on a dry world, whose ice the wind keeps bare (as the lakes of Antarctica's Dry Valleys).
float iceSnow(PlanetClimate c, float jitter) {
  return smoothstep(40.0, 260.0, c.rain * (1.0 + 0.5 * jitter));
}

// Its cloud cover against its world's mean: more where its air rises wet (rain), less where it sinks
// dry (the deserts' subtropical highs), as satellites see them (ISCCP: over 80% along the storm tracks
// and the ITCZ, under 30% over the great deserts).
float cloudiness(PlanetClimate c) {
  return mix(0.45, 1.4, smoothstep(5.0, 8.0, log(c.rain + 1.0)));
}

// How much of the sky (0..1) clouds cover in climate `c` where they cover `mean` of the world's: the wettest skies near
// a closed one, but only a wholly clouded world's is.
float cloudsUnder(PlanetClimate c, float mean) {
  float more = cloudiness(c);
  mean = clamp(mean, 0.0, 1.0);
  return more <= 1.0 ? mean * more : 1.0 - pow(1.0 - mean, more);
}

#endif
