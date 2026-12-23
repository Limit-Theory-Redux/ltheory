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
};

// The climate at `height` (m above its sea) from its map's texel, at `season` (0..1 of its year from
// its northern spring equinox).
PlanetClimate planetClimate(vec4 texel, float height, float season) {
  float a = 6.2831853 * season;
  float mean = texel.x - kLapse * max(height, 0.0);
  float swing = length(texel.yz);
  return PlanetClimate(mean, mean + texel.y * cos(a) - texel.z * sin(a), mean + swing, mean - swing,
                       max(texel.w, 0.0));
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
  float wet = smoothstep(0.12, 0.9, c.rain / max(evaporation, 1.0) * (1.0 + 0.3 * jitter));
  float warm = smoothstep(kMelt, kMelt + 10.0, c.warmest + 2.0 * jitter);
  return wet * mix(0.25, 1.0, warm) * smoothstep(kMelt - 2.0, kMelt + 2.0, c.warmest);
}

// Snow and ice (0..1) on land with climate `c`: ice sheets where even its warmest season stays frozen
// (Koppen's EF) and any snow falls; snow lying where it is below freezing now and enough falls.
float landSnow(PlanetClimate c, float jitter) {
  float sheet = 1.0 - smoothstep(kMelt - 3.0, kMelt + 1.0, c.warmest + 1.5 * jitter);
  float lying = 1.0 - smoothstep(kMelt - 4.0, kMelt - 0.5, c.now + 1.5 * jitter);
  return max(sheet * smoothstep(5.0, 60.0, c.rain), lying * smoothstep(30.0, 250.0, c.rain));
}

// Sea ice (0..1) with climate `c`: where its surface's water freezes, at -1.8 C (sea water's), now.
float seaIce(PlanetClimate c, float jitter) {
  return 1.0 - smoothstep(kMelt - 4.0, kMelt - 1.8, c.now + 1.5 * jitter);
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
