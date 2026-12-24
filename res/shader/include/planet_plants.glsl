#ifndef include_planet_plants
#define include_planet_plants

/* -- What grows on a world with plants, and where ------------------------------------------
   Its woods: how much of the ground tree crowns and shrubs cover, how high they stand, how broad their crowns are and
   of which kind, from its climate there (include/planet_climate). The trees drawn near the eye (gen/terrain_trees)
   and the ground that shows them from farther off (include/planet_surface) both read this, so a wood lies where it
   lies from any distance.
   - Water: M, the rain over what warm ground can give back (Holdridge). Trees from 0.15 of it, as many as they may be
     from 0.75 (Sankaran et al. 2005: the most rises with rain, then levels off). Between 0.6 and 1.6 ground is either
     closed forest or open savanna, hardly ever half wooded, fire keeping it one or the other, each in stretches of
     tens of kilometres with a sharp edge (Staver et al. 2011); past that forest.
   - Warmth: trees where the season they grow in (days over 0.9 C) lasts over about three months and has a mean
     of 6.4 C (Paulsen and Korner 2014), low and scattered toward that line.
   - Rivers: a strip of trees along each, whatever the rain.
   - Kinds: broadleaf trees; conifers where winters freeze hard or summers are short, half of them where a year's
     days over 5 C add up to 900 degree-days (Dallmeyer et al. 2019, after BIOME4); flat-topped trees over savanna;
     shrubs, most of them where there is too little water for trees.
---------------------------------------------------------------------------------- */

#include planet_climate
#include planet_ground
#include terrain_tree_shape

struct Woods {
  float trees;    // the share of the ground under their crowns
  float shrubs;   // the share of it under shrubs, where no tree stands
  float height;   // the trees' (metres)
  float crown;    // their crowns' breadth (metres)
  float conifer;  // the share of them that are conifers
  float umbrella; // the share of them that are flat-topped
  float water;    // the ground's water, M
  float bare;     // how far the broadleaf trees have shed their leaves (0..1)
  float autumn;   // how far their leaves have turned
};

const Woods kNoWoods = Woods(0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0);

// How wooded a stretch of land is by chance (about -1..1) at `p`, seen at the footprint `foot` (radians): broad
// stretches with frayed edges. `known` how much of it the pixel shows.
float woodsChance(PlanetPoint p, float radiusM, float foot, float seed, out float known) {
  uint salt = uint(seed * 65535.0) + 1500u;
  known = detailFade(foot, radiusM / 24000.0);
  if (known <= 0.0) return 0.0;
  return 1.5 * (placeNoiseValue(p, 24000.0, radiusM, foot, salt)
                + 0.45 * placeNoiseValue(p, 5200.0, radiusM, foot, salt + 1u)
                + 0.22 * placeNoiseValue(p, 1100.0, radiusM, foot, salt + 2u)
                + 0.12 * placeNoiseValue(p, 260.0, radiusM, foot, salt + 3u));
}

// How damp (0..1) a river keeps the ground beside it as far as its water soaks: `wide` the river's half-width, `beside`
// how far the ground lies outside its bed, `bed` the bed's half-width (radians), seen at the footprint `foot`.
float woodsDamp(float wide, float beside, float bed, float foot) {
  float reach = min(1.5 * bed, 6.0 * wide);
  return reach > 0.0 ? 1.0 - smoothstep(0.0, 1.0, (beside + 0.3 * foot) / max(reach, foot)) : 0.0;
}

// Its year: seven of its months stand for twelve, the way down as warm as the way up.
const float kYearTurn[7] = float[7](1.0, 0.866, 0.5, 0.0, -0.5, -0.866, -1.0);

// The ground's water, M: a year's rain over what its warmth can give back (Holdridge).
float groundWater(PlanetClimate c) {
  float middle = 0.5 * (c.warmest + c.coldest) - kMelt, swing = 0.5 * (c.warmest - c.coldest);
  float bio = 0.0;
  for (int i = 0; i < 7; ++i) bio += (i == 0 || i == 6 ? 1.0 : 2.0) * clamp(middle + swing * kYearTurn[i], 0.0, 30.0);
  return c.rain / max(58.93 * bio / 12.0, 1.0);
}

// The woods where the climate is `c`, on ground rising `steep` over its run, `damp` (0..1) by a river. `chance` and
// `known` as `woodsChance` has them.
Woods woodsAt(PlanetClimate c, float chance, float known, float steep, float damp) {
  if (c.warmest < kMelt + 3.0) return kNoWoods;
  float middle = 0.5 * (c.warmest + c.coldest) - kMelt, swing = 0.5 * (c.warmest - c.coldest);
  float months = 0.0, grown = 0.0, over5 = 0.0;
  for (int i = 0; i < 7; ++i) {
    float t = middle + swing * kYearTurn[i], share = i == 0 || i == 6 ? 1.0 : 2.0;
    float grows = share * smoothstep(-0.6, 2.4, t);
    months += grows;
    grown += grows * t;
    over5 += share * max(t - 5.0, 0.0);
  }
  Woods w = kNoWoods;
  w.water = max(groundWater(c), 1.15 * damp);
  float season = grown / max(months, 1e-3);
  float warm = smoothstep(4.8, 7.6, season + 0.7 * chance) * smoothstep(2.2, 3.6, months);

  float most = smoothstep(0.15, 0.75, w.water);
  // Forest or savanna: the wetter, the more of it is forest.
  float line = mix(1.0, -1.2, smoothstep(0.55, 1.65, max(w.water, 1.4 * damp)));
  float forest = mix(0.5 - 0.5 * line, smoothstep(line - 0.05, line + 0.05, chance), known);
  float cold = 1.0 - smoothstep(-14.0, 1.0, c.coldest - kMelt);
  float hot = smoothstep(8.0, 16.0, c.coldest - kMelt);
  float closed = mix(0.88, 0.55, cold), open = 0.05 + 0.24 * smoothstep(0.2, 1.3, w.water);
  // Trees hold to slopes up to some 40 degrees.
  float holds = 1.0 - smoothstep(0.65, 1.05, steep);
  w.trees = most * warm * holds * mix(open, closed, forest);
  float brief = 1.0 - smoothstep(600.0, 1200.0, 30.4 * over5);
  w.conifer = smoothstep(0.25, 0.75, max(cold, brief) + 0.2 * chance);
  w.umbrella = hot * (1.0 - forest);
  float tall = mix(mix(20.0, 30.0, hot), 18.0, w.conifer);
  w.height = mix(8.0, tall, forest) * mix(0.35, 1.0, warm);
  w.crown = 2.0 * mix(mix(treeCrown(kTreeBroad, w.height).x, treeCrown(kTreeUmbrella, w.height).x, w.umbrella),
                      treeCrown(kTreeSpruce, w.height).x, w.conifer);
  // Shrubs: past the trees' reach where it is dry or cold, and among them.
  float dry = smoothstep(0.08, 0.2, w.water) * (1.0 - smoothstep(0.55, 1.2, w.water));
  float cool = (1.0 - warm) * smoothstep(0.25, 0.6, w.water) * smoothstep(5.0, 9.0, c.warmest - kMelt);
  w.shrubs = (1.0 - smoothstep(0.8, 1.2, steep)) * max(0.32 * dry, 0.3 * cool)
           * mix(1.0, saturate(0.7 + 0.9 * chance), known);
  float now = c.now - kMelt;
  w.bare = 1.0 - smoothstep(1.5, 6.0, now);
  w.autumn = c.before > 0.0 ? 1.0 - smoothstep(6.0, 12.0, now) : 0.0;
  return w;
}

// How far (0..1) grass has dried out where the ground's water is `water`: straw on steppe, green in wet country.
float grassParched(float water) {
  return 0.7 * (1.0 - smoothstep(0.3, 1.1, water));
}

// A crown's colour: broadleaf by its season, a conifer's dark needles. `plant` the world's own plants' colour.
vec3 crownColor(vec3 plant, float conifer, float bare, float autumn, float tint) {
  vec3 leaf = plant * mix(vec3(0.42, 0.5, 0.4), vec3(0.62, 0.62, 0.42), tint);
  // Turned: brown, russet and ochre to a dull yellow, each tree its own.
  vec3 turned = tint < 0.5 ? mix(vec3(0.07, 0.04, 0.018), vec3(0.115, 0.045, 0.014), 2.0 * tint)
                           : mix(vec3(0.115, 0.045, 0.014), vec3(0.14, 0.095, 0.022), 2.0 * tint - 1.0);
  leaf = mix(leaf, turned, 0.9 * autumn);
  leaf = mix(leaf, vec3(0.085, 0.07, 0.055), bare);
  return mix(leaf, plant * mix(vec3(0.24, 0.27, 0.42), vec3(0.34, 0.34, 0.46), tint), conifer);
}

// The share of level ground that trees `height` high, crowns `crown` broad over the share `trees` of it, shade from
// a star at the sine `high` of its elevation: every crown's shadow is as long as the light is low, and they overlap.
float woodsShade(float trees, float height, float crown, float high) {
  float along = 1.0 + 0.8 * height / max(crown, 0.1) * sqrt(max(1.0 - high * high, 0.0)) / max(high, 0.08);
  return 1.0 - pow(1.0 - min(trees, 0.98), along);
}

// How much higher than broad the crowns are that a wood is given as where its share of crowns alone is kept, and that
// share, so that it shades as the wood does.
const float kWoodTall = 1.7;
float woodsAlike(float trees, float height, float crown) {
  return 1.0 - pow(1.0 - min(trees, 0.98), height / (kWoodTall * max(crown, 0.1)));
}

// The light a wood leaves what stands on its ground, on the whole: x of the star's, `high` the sine of its elevation, y
// of the sky's. The wood as `woodsShade` has it.
vec2 woodsLight(float trees, float height, float crown, float high) {
  return vec2(1.0 - 0.85 * woodsShade(trees, height, crown, high), 1.0 - 0.6 * trees);
}

// The same where the climate is `c` at the direction `n`. `plants` the world's share of plants.
vec2 woodsLeave(PlanetClimate c, vec3 n, float radiusM, float seed, float plants, float high) {
  if (plants <= 0.0) return vec2(1.0);
  float known;
  float chance = woodsChance(planetPoint(n), radiusM, 0.0, seed, known);
  Woods w = woodsAt(c, chance, known, 0.0, 0.0);
  return woodsLight(w.trees * plants, w.height, w.crown, high);
}

#endif
