#include fragment
#include math

/* -- Planet bake ----------------------------------------------------------------
   Fills a planet's cube maps from its recipe (PlanetRecipes.lua), one pass
   per map (`pass`):
     0 surface  RGB the albedo (square root: RGBA8 keeps the dark tones),
                A the sea (1 water, the glint)
     1 detail   RGB the object-space normal (* 0.5 + 0.5),
                A what glows of itself (square root)
     2 clouds   R the cloud cover
   `archetype` picks the generator: 0 land and sea (terrestrial), 1 arid
   (dust plains, basalt, canyons), 2 cratered (airless rock and metal),
   3 lava (a dark crust split by molten channels), 4 giant (bands and storms),
   5 carbon (graphite, tar seas, diamond seams), 6 crystal (faceted fields in
   dark rock), 7 shattered (plates round an open wound), 8 living (one
   organism over land and shallows), 9 city (from pole to pole).
----------------------------------------------------------------------------- */

#group 2
layout(std140) uniform Params {
  vec4 genLook;   // face data written by TexGen.Cube (must stay the first three members)
  vec4 genUp;
  vec4 genSize;   // x = face size in pixels
  vec3 seedOffset; // where in the noise this planet is
  float pass;      // 0 surface, 1 detail, 2 clouds
  vec3 colDeep;    // deep sea
  float archetype;
  vec3 colShallow; // shelf sea
  float seaLevel;  // raises the sea (0 about half land)
  vec3 colSand;    // dry land
  float landScale; // continent size (1 Earth-like, more: smaller, more of them)
  vec3 colGrass;   // wet land
  float mountains; // range height (1 Earth-like)
  vec3 colForest;  // wettest land
  float moisture;  // wetter (+) or drier (-)
  vec3 colRock;    // slopes and peaks
  float iceCap;    // sine of the latitude the polar ice starts at (1 none)
  vec3 colTundra;  // cold land
  float cities;    // how much of the habitable land (a city: of it) is lit at night (0 none)
  vec3 colSnow;    // snow and ice
  float cloudCover; // cloud cover (0 none, 1 Earth-like)
  float relief;    // bump strength of the terrain in the normal
  float frozen;    // 1: the sea is ice (no glint, cracked)
  float craters;   // crater density (0 none .. 1 saturated)
  float melt;      // how much of a lava world's crust is molten (a giant: its heat's glow)
  vec3 storm1;     // a giant's storms (planetgen/giant; 0 none), a shattered world's wound
  float bands;     // a giant's bands from equator to pole
  vec3 storm2;
  float turbulence; // how far eddies push the bands' edges about
  vec3 storm3;
  float stain;     // how strongly minerals colour a cratered world (a sea: plankton; crystal: its extent)
  float cloudSoft; // 0 clouds with edges .. 1 a soft veil
};

#include texcube
#include planetgen/noise
#include planetgen/terrestrial
#include planetgen/craters
#include planetgen/giant
#include planetgen/cells
#include planetgen/exotic

// -- Land and sea (archetype 0) -------------------------------------------------

vec3 terrestrialAlbedo(vec3 p, float lat, float h, float cont, float mtn, out float sea) {
  sea = 0.0;
  vec3 alb;
  if (cont < 0.0) {
    alb = mix(colShallow, colDeep, smoothstep(0.0, 0.10, -cont));
    // Blooms of plankton, drawn out by the currents
    if (stain > 0.0) {
      vec3 w = pgWarp(p * 3.0, 5);
      alb = mix(alb, colShallow, smoothstep(-0.25, 0.35, pgFbm(p * 1.3 + w * 0.5, 6)) * stain);
      alb = mix(alb, colGrass, smoothstep(0.1, 0.35, pgFbm(p * 4.0 + w * 1.6, 7)) * 0.6 * stain);
    }
    sea = 1.0 - frozen;
    // Frozen seas: pack ice, mottled and cracked
    float cracks = smoothstep(0.035, 0.0, abs(pgNoise(p * 7.0))) + smoothstep(0.02, 0.0, abs(pgNoise(p * 19.0)));
    alb *= mix(1.0, (0.85 + 0.3 * (pgFbm(p * 9.0, 4) * 0.5 + 0.5)) * (1.0 - 0.35 * min(cracks, 1.0)), frozen);
  } else {
    float wet = pgMoisture(p, lat, moisture);
    // Each ground varies within itself: dark gravel and pale dunes, thin and
    // thick growth
    float broad = pgFbm(p * 7.0 + 21.0, 6), fine = pgFbm(p * 32.0 + 5.0, 6);
    float tone = smoothstep(-0.35, 0.35, broad + fine * 0.6);
    vec3 sand = mix(mix(colSand, colRock, 0.55), colSand * 1.12, tone);
    alb = mix(sand, colGrass * (0.7 + 0.6 * tone), smoothstep(0.25, 0.5, wet));
    alb = mix(alb, colForest * (0.75 + 0.5 * tone), smoothstep(0.5, 0.75, wet));
    alb = mix(alb, colTundra, smoothstep(0.55, 0.70, lat));
    float rock = mtn * mountains;
    alb = mix(alb, colRock, clamp(smoothstep(0.25, 0.6, rock) + smoothstep(0.35, 0.55, h), 0.0, 1.0));
    // Hills and the valleys between them, seen even with the star overhead,
    // when no slope is in shade: worn ground is dark low down, pale on the crests
    // Strongest in the ranges, and here and there on the plains: everywhere
    // alike, the crests join up into a net
    float hills = pgRidge(p * 9.0 * landScale + pgWarp(p * 4.0, 6) * 1.6, 8);
    float hilly = clamp(0.1 + 0.6 * smoothstep(-0.05, 0.35, pgFbm(p * 4.0 + 41.0, 5)) + rock * 1.2, 0.0, 1.0);
    alb *= mix(1.0, mix(0.5, 1.25, smoothstep(0.15, 0.95, hills)), hilly);
    alb = mix(alb, colSnow, smoothstep(0.50, 0.60, h + lat * 0.35));
    alb *= 0.8 + 0.4 * (pgFbm(p * 60.0, 5) * 0.5 + 0.5);
  }
  float ice = pgIceCap(p, lat, iceCap);
  sea *= 1.0 - ice;
  return mix(alb, colSnow, ice);
}

// The lights of the night side: clustered points near coasts, in the low
// habitable land
float terrestrialLights(vec3 p, vec3 n, float lat, float h, float cont) {
  if (cities <= 0.0 || cont < 0.0) return 0.0;
  vec3 cp = n * genSize.x * 0.35 + seedOffset;
  float pt = smoothstep(0.5, 0.0, length(fract(cp) - 0.5)) * step(0.8, pgHash(floor(cp)));
  float settle = smoothstep(0.62, 0.85, pgFbm(p * 5.0 + 2.0, 5) * 0.5 + 0.5
                 + 0.22 * smoothstep(0.08, 0.0, cont));
  settle *= smoothstep(0.30, 0.15, h) * step(lat, 0.72) * (1.0 - pgIceCap(p, lat, iceCap));
  return clamp((pt + 0.08) * settle * cities, 0.0, 1.0);
}

// -- Arid (archetype 1) ----------------------------------------------------------
// colSand the low plains, colRock the high ground, colForest dark basalt,
// colShallow the canyon floors, colSnow the polar frost

float aridCanyon(vec3 p) {
  return smoothstep(0.92, 0.99, pgRidge(p * 1.8 + 7.0, 6));
}

float aridHeight(vec3 p, out float cont) {
  cont = pgFbm(p * 1.4 * landScale, 6);
  return cont * 0.5 + pgRidge(p * 4.0, 9) * 0.4 * mountains - aridCanyon(p) * 0.25;
}

vec3 aridAlbedo(vec3 p, float lat, float cont) {
  vec3 alb = mix(colSand, colRock, smoothstep(-0.3, 0.4, cont));
  alb = mix(alb, colForest, smoothstep(0.0, 0.3, pgFbm(p * 2.2 + 4.0, 6)) * 0.85);
  alb = mix(alb, colShallow, aridCanyon(p));
  // wind streaks: dust dragged east-west
  alb *= 0.9 + 0.2 * (pgFbm(vec3(p.x * 3.0, p.y * 24.0, p.z * 3.0), 4) * 0.5 + 0.5);
  alb *= 0.85 + 0.3 * (pgFbm(p * 70.0, 4) * 0.5 + 0.5);
  return mix(alb, colSnow, pgIceCap(p, lat, iceCap));
}

// -- Cratered (archetype 2) ------------------------------------------------------
// colSand the highlands, colGrass patches of them, colRock the dark basins
// (maria), colForest a mineral mottle, colShallow the cracks of an icy one
// (`frozen`), colTundra fresh ejecta, colSnow polar ice

float crateredBasins(vec3 p) {
  return smoothstep(-0.05, 0.25, pgFbm(p * 1.2 * landScale + 3.0, 5) - seaLevel);
}

float crateredHeight(vec3 p, out float fresh) {
  float basins = crateredBasins(p);
  float h = pgFbm(p * 2.0, 6) * 0.15 * mountains + pgRidge(p * 5.0, 6) * 0.05 * mountains;
  h = h * mix(1.0, 0.4, basins) - basins * 0.05;
  return h + pgCraters(p, craters, fresh);
}

vec3 crateredAlbedo(vec3 p, float lat, float fresh) {
  float basins = crateredBasins(p);
  vec3 alb = mix(colSand, colGrass, smoothstep(-0.15, 0.3, pgFbm(p * 1.7 + 29.0, 5)) * stain);
  alb = mix(alb, colRock, basins);
  // The mineral lies thickest in the basins, and is flung about by impacts
  alb = mix(alb, colForest, smoothstep(-0.1, 0.35, pgFbm(p * 4.0 + 17.0, 5) + basins * 0.15) * stain);
  if (frozen > 0.0) {
    // Long cracks through the ice, stained by what wells up in them
    vec3 q = p + pgWarp(p * 1.3, 3) * 0.35;
    float wide = smoothstep(0.018, 0.005, abs(pgNoise(q * 2.3))) * smoothstep(-0.25, 0.1, pgNoise(q * 1.9 + 8.0));
    float fine = smoothstep(0.022, 0.007, abs(pgNoise(q * 6.1 + 3.0))) * smoothstep(-0.05, 0.25, pgNoise(q * 2.7 + 5.0));
    float crack = max(wide, fine * 0.7);
    alb = mix(alb, colShallow, crack * 0.75 * frozen);
  }
  alb *= 0.8 + 0.4 * (pgFbm(p * 50.0, 4) * 0.5 + 0.5);
  alb = mix(alb, colTundra, clamp(fresh, 0.0, 1.0) * 0.6);
  return mix(alb, colSnow, pgIceCap(p, lat, iceCap));
}

// -- Lava (archetype 3) ----------------------------------------------------------
// colForest the dark crust, colRock the lighter crust, colShallow the cooling
// rims of the channels

float lavaRidge(vec3 p) {
  return pgRidge(p * 3.2 * landScale + pgWarp(p * 2.0, 4) * 0.8, 8);
}

float lavaMelt(vec3 p, float r) {
  return smoothstep(1.0 - 0.45 * melt, 1.0 - 0.15 * melt, r) * smoothstep(-0.1, 0.3, pgFbm(p * 1.5 + 9.0, 4) + melt * 0.3);
}

// -- Giant (archetype 4) ---------------------------------------------------------
// colSand, colRock, colForest, colGrass the bands, colShallow the storms,
// colTundra the poles

// A level for each band, with seeded steps between them
float giantLevel(float x, float salt) {
  float i = floor(x);
  float s = floor(seedOffset.x * 97.0);
  return mix(pgHash(vec3(i, salt, s)), pgHash(vec3(i + 1.0, salt, s)), smoothstep(0.25, 0.75, x - i));
}

// The bands at `n`: x the broad ones, y the narrow ones, [0, 1] both
vec2 giantBands(vec3 n) {
  // the storms wind the bands about them
  n = pgStormTurn(n, storm1, 2.5);
  n = pgStormTurn(n, storm2, 2.5);
  n = pgStormTurn(n, storm3, 2.5);
  vec3 p = n + seedOffset;
  vec3 w = pgWarp(vec3(p.x * 2.0, p.y * 6.0, p.z * 2.0), 4);
  float eddy = pgFbm(vec3(p.x * 4.0, p.y * 16.0, p.z * 4.0) + w * 2.5, 7);
  // the narrow curls along the bands' edges
  float curl = pgFbm(vec3(p.x * 11.0, p.y * 30.0, p.z * 11.0) + w * 5.0, 5);
  float b = n.y + (w.x * 0.05 + eddy * 0.06 + curl * 0.025) * turbulence;
  return vec2(giantLevel(b * bands, 1.0), giantLevel(b * bands * 3.1 + 40.0, 2.0) + (eddy + curl) * 0.35);
}

vec3 giantAlbedo(vec3 n) {
  vec2 v = giantBands(n);
  float x = v.x * 0.75 + v.y * 0.25;
  vec3 alb = mix(colSand, colRock, smoothstep(0.2, 0.5, x));
  alb = mix(alb, colForest, smoothstep(0.5, 0.75, x));
  alb = mix(alb, colGrass, smoothstep(0.65, 0.95, v.y) * 0.7);
  alb = mix(alb, colTundra, smoothstep(0.72, 0.97, abs(n.y) + (v.y - 0.5) * 0.08));
  float d = min(pgStormDist(n, storm1), min(pgStormDist(n, storm2), pgStormDist(n, storm3)));
  // a pale collar round each storm, then its own colour, banded as it winds
  alb = mix(alb, colGrass, smoothstep(1.5, 1.0, d) * 0.35);
  return mix(alb, colShallow * (0.75 + 0.5 * v.y), smoothstep(1.15, 0.55, d));
}

// -- Carbon (archetype 5) ---------------------------------------------------------
// colSand the lighter graphite, colRock the darker, colForest the tarnish,
// colDeep the tar, colTundra the diamond

float carbonTar(float land) {
  return smoothstep(0.02, -0.01, land - seaLevel);
}

vec3 carbonAlbedo(vec3 p, out float shine) {
  float land = pgCarbonLand(p, landScale);
  vec3 alb = mix(colRock, colSand, smoothstep(-0.2, 0.4, land + pgFbm(p * 9.0, 5) * 0.2));
  alb = mix(alb, colForest, smoothstep(0.0, 0.4, pgFbm(p * 3.0 + 21.0, 6)) * 0.6);
  alb *= 0.8 + 0.4 * (pgFbm(p * 50.0, 4) * 0.5 + 0.5);
  float seam = pgCarbonSeam(p), tar = carbonTar(land);
  alb = mix(alb, colTundra, seam * 0.8);
  shine = max(tar, seam * 0.8);
  return mix(alb, colDeep, tar);
}

// -- Crystal (archetype 6) --------------------------------------------------------
// colSand and colRock the rock, colGrass and colForest the crystal's two
// hues, colSnow its brightest facets

vec3 crystalAlbedo(vec3 p, out float shine) {
  float field = pgCrystalField(p, stain);
  vec3 big, small;
  pgFacets(p, 24.0, big);
  pgFacets(p, 70.0, small);
  vec3 rock = mix(colRock, colSand, pgFbm(p * 6.0, 6) * 0.5 + 0.5);
  float hue = pgFbm(p * 1.2 + 30.0, 4) + 0.25 * (pgHash(big) - 0.5);
  vec3 facet = mix(colGrass, colForest, smoothstep(-0.2, 0.25, hue));
  facet = mix(facet, colSnow, pow(pgHash(small + 9.0), 3.0) * 0.6);
  facet *= 0.6 + 0.55 * pgHash(big + 2.0);
  shine = field;
  return mix(rock, facet, field);
}

// -- Shattered (archetype 7) ------------------------------------------------------
// colSand and colRock the crust, a plate somewhere between; colForest the
// scorched rock in the cracks

vec3 shatteredAlbedo(vec3 n, vec3 p) {
  float plate, gap, rim, heat, core;
  pgShatter(n, p, landScale, storm1, plate, gap, rim, heat, core);
  vec3 alb = mix(colRock, colSand, plate) * (0.75 + 0.5 * (pgFbm(p * 9.0, 6) * 0.5 + 0.5));
  alb *= 1.0 + rim * 0.6; // fresh rock along the breaks
  return mix(alb, colForest, max(gap, core));
}

// -- Living (archetype 8) ---------------------------------------------------------
// colGrass and colForest its green growth, colSand the red, colRock the
// veins, colShallow the teeming shallows, colDeep the sea

vec3 livingAlbedo(vec3 p, float cont, out float sea) {
  sea = cont < 0.0 ? 1.0 : 0.0;
  if (cont < 0.0) {
    float shelf = smoothstep(-0.13, 0.0, cont);
    vec3 water = mix(colDeep, colShallow, shelf);
    return mix(water, colGrass, shelf * smoothstep(0.0, 0.3, pgFbm(p * 14.0, 5)) * 0.6);
  }
  vec3 alb = mix(colForest, colGrass, pgFbm(p * 4.0 + 2.0, 6) * 0.5 + 0.5);
  alb = mix(alb, colSand, smoothstep(-0.02, 0.22, pgFbm(p * 2.1 + 15.0, 6)) * 0.9);
  alb = mix(alb, colRock, pgVeins(p) * 0.55);
  return alb * (0.8 + 0.4 * (pgFbm(p * 50.0, 4) * 0.5 + 0.5));
}

float livingGlow(vec3 p, float cont, float veins) {
  if (cont < 0.0) {
    float shelf = smoothstep(-0.13, 0.0, cont);
    return shelf * (0.2 + 0.5 * smoothstep(0.0, 0.3, pgFbm(p * 18.0, 5)));
  }
  return veins * smoothstep(-0.15, 0.3, pgFbm(p * 2.6 + 3.0, 5));
}

// -- City (archetype 9) -----------------------------------------------------------
// colSand and colRock the blocks, colForest rust, colTundra the streets,
// colDeep the dead seas

float citySea(vec3 p) {
  return smoothstep(0.02, -0.01, pgFbm(p * 1.25 * landScale + pgWarp(p * 1.1, 4) * 0.9, 5) - seaLevel);
}

vec3 cityAlbedo(vec3 p, out float sea) {
  vec3 district, quarter, block, inBlock;
  float artery, road;
  pgCity(p, district, quarter, block, inBlock, artery, road);
  vec3 alb = mix(colRock, colSand, pgHash(quarter) * 0.6 + pgHash(block) * 0.4);
  alb = mix(alb, colForest, smoothstep(0.0, 0.4, pgFbm(p * 3.0, 5)) * 0.6);
  alb *= 0.75 + 0.4 * pgHash(district + 3.0);
  alb = mix(alb, colTundra, max(artery, road * 0.55) * 0.6);
  sea = citySea(p);
  return mix(alb, colDeep, sea);
}

float cityGlow(vec3 p, float sea) {
  if (sea >= 1.0) return 0.0;
  vec3 district, quarter, block, inBlock;
  float artery, road;
  pgCity(p, district, quarter, block, inBlock, artery, road);
  float busy = pgHash(quarter + 4.0);
  float lamp = step(0.45, pgHash(block + 7.0)) * smoothstep(0.5, 0.1, length(inBlock));
  float light = lamp * busy * busy + artery * 0.5 + road * 0.1 * busy + 0.05 * busy;
  return clamp(light * pgCityAlive(p, district, cities) * (1.0 - sea), 0.0, 1.0);
}

// -- All archetypes --------------------------------------------------------------

// Height (about [-0.6, 1]) at the unit direction `n`; `isSea` is 1 where it
// is a sea surface (no bumps)
float heightAt(vec3 n, out float isSea) {
  vec3 p = n + seedOffset;
  isSea = 0.0;
  if (archetype < 0.5) {
    float cont, mtn;
    float h = pgTerrain(p, landScale, seaLevel, mountains, cont, mtn);
    isSea = cont < 0.0 ? 1.0 : 0.0;
    float fr;
    return h + pgCraters(p, craters, fr);
  }
  if (archetype < 1.5) {
    float cont, fr;
    return aridHeight(p, cont) + pgCraters(p, craters, fr);
  }
  if (archetype < 2.5) {
    float fr;
    return crateredHeight(p, fr);
  }
  if (archetype > 3.5) {
    if (archetype < 4.5) return 0.0;
    vec3 id;
    if (archetype < 5.5) {
      float land = pgCarbonLand(p, landScale);
      isSea = carbonTar(land);
      return land * 0.5 + pgRidge(p * 3.4, 9) * 0.5 * mountains + pgFacets(p, 90.0, id) * 14.0 * pgCarbonSeam(p);
    }
    if (archetype < 6.5) {
      float facets = pgFacets(p, 24.0, id) * 12.0 + pgFacets(p, 70.0, id) * 9.0;
      return pgRidge(p * 4.0, 8) * 0.35 * mountains + facets * pgCrystalField(p, stain);
    }
    if (archetype < 7.5) {
      float plate, gap, rim, heat, core;
      pgShatter(n, p, landScale, storm1, plate, gap, rim, heat, core);
      return pgRidge(p * 5.0, 8) * 0.45 * mountains + plate * 0.03 - gap * 0.05;
    }
    if (archetype < 8.5) {
      float cont, mtn;
      float h = pgTerrain(p, landScale, seaLevel, mountains, cont, mtn);
      isSea = cont < 0.0 ? 1.0 : 0.0;
      return h + pgVeins(p) * 0.02;
    }
    vec3 center;
    isSea = citySea(p);
    pgCell(p * 110.0, id, center);
    return pgHash(id + 11.0) * 0.008 + pgFbm(p * 50.0, 4) * 0.02;
  }
  float r = lavaRidge(p);
  return r * 0.3 - lavaMelt(p, r) * 0.2 + pgFbm(p * 6.0, 4) * 0.1;
}

// What glows of itself at `n` (city lights, molten rock), [0, 1]
float glowAt(vec3 n) {
  vec3 p = n + seedOffset;
  if (archetype < 0.5) {
    if (cities <= 0.0) return 0.0;
    float cont, mtn;
    float h = pgTerrain(p, landScale, seaLevel, mountains, cont, mtn);
    return terrestrialLights(p, n, abs(n.y), h, cont);
  }
  if (archetype < 2.5) return 0.0;
  if (archetype > 4.5) {
    if (archetype < 6.5) return 0.0;
    if (archetype < 7.5) {
      float plate, gap, rim, heat, core;
      pgShatter(n, p, landScale, storm1, plate, gap, rim, heat, core);
      return heat;
    }
    if (archetype > 8.5) return cityGlow(p, citySea(p));
    float cont = pgContinents(p, landScale, seaLevel);
    return livingGlow(p, cont, cont < 0.0 ? 0.0 : pgVeins(p));
  }
  if (archetype > 3.5) return melt > 0.0 ? melt * (0.35 + 0.65 * clamp(giantBands(n).x, 0.0, 1.0)) : 0.0;
  float r = lavaRidge(p);
  return clamp(lavaMelt(p, r) + smoothstep(0.75, 0.92, r) * 0.15, 0.0, 1.0);
}

// Height, sea mask, and glow at the centre direction `n`, sharing noise
// evaluations between height and glow
float heightAndGlowAt(vec3 n, out float isSea, out float glow) {
  vec3 p = n + seedOffset;
  isSea = 0.0;
  glow = 0.0;
  if (archetype < 0.5) {
    float cont, mtn;
    float h = pgTerrain(p, landScale, seaLevel, mountains, cont, mtn);
    isSea = cont < 0.0 ? 1.0 : 0.0;
    if (cities > 0.0) glow = terrestrialLights(p, n, abs(n.y), h, cont);
    float fr;
    return h + pgCraters(p, craters, fr);
  }
  if (archetype < 1.5) {
    float cont, fr;
    return aridHeight(p, cont) + pgCraters(p, craters, fr);
  }
  if (archetype < 2.5) {
    float fr;
    return crateredHeight(p, fr);
  }
  if (archetype > 3.5) {
    if (archetype < 4.5) {
      glow = melt > 0.0 ? melt * (0.35 + 0.65 * clamp(giantBands(n).x, 0.0, 1.0)) : 0.0;
      return 0.0;
    }
    vec3 id;
    if (archetype < 5.5) {
      float land = pgCarbonLand(p, landScale);
      isSea = carbonTar(land);
      return land * 0.5 + pgRidge(p * 3.4, 9) * 0.5 * mountains + pgFacets(p, 90.0, id) * 14.0 * pgCarbonSeam(p);
    }
    if (archetype < 6.5) {
      float facets = pgFacets(p, 24.0, id) * 12.0 + pgFacets(p, 70.0, id) * 9.0;
      return pgRidge(p * 4.0, 8) * 0.35 * mountains + facets * pgCrystalField(p, stain);
    }
    if (archetype < 7.5) {
      float plate, gap, rim, heat, core;
      pgShatter(n, p, landScale, storm1, plate, gap, rim, heat, core);
      glow = heat;
      return pgRidge(p * 5.0, 8) * 0.45 * mountains + plate * 0.03 - gap * 0.05;
    }
    if (archetype < 8.5) {
      float cont, mtn;
      float h = pgTerrain(p, landScale, seaLevel, mountains, cont, mtn);
      isSea = cont < 0.0 ? 1.0 : 0.0;
      float veins = cont < 0.0 ? 0.0 : pgVeins(p);
      glow = livingGlow(p, cont, veins);
      return h + veins * 0.02;
    }
    vec3 center;
    isSea = citySea(p);
    glow = cityGlow(p, isSea);
    pgCell(p * 110.0, id, center);
    return pgHash(id + 11.0) * 0.008 + pgFbm(p * 50.0, 4) * 0.02;
  }
  float r = lavaRidge(p);
  float m = lavaMelt(p, r);
  glow = clamp(m + smoothstep(0.75, 0.92, r) * 0.15, 0.0, 1.0);
  return r * 0.3 - m * 0.2 + pgFbm(p * 6.0, 4) * 0.1;
}

// Albedo at `n`, `sea` 1 where water (or tar, or a crystal's face) glints
vec3 albedoAt(vec3 n, out float sea) {
  vec3 p = n + seedOffset;
  float lat = abs(n.y);
  sea = 0.0;
  if (archetype < 0.5) {
    float cont, mtn;
    float h = pgTerrain(p, landScale, seaLevel, mountains, cont, mtn);
    return terrestrialAlbedo(p, lat, h, cont, mtn, sea);
  }
  if (archetype < 1.5) {
    float cont, fresh;
    aridHeight(p, cont);
    pgCraters(p, craters, fresh);
    return mix(aridAlbedo(p, lat, cont), colTundra, clamp(fresh, 0.0, 1.0) * 0.4);
  }
  if (archetype < 2.5) {
    float fresh;
    crateredHeight(p, fresh);
    return crateredAlbedo(p, lat, fresh);
  }
  if (archetype > 3.5) {
    if (archetype < 4.5) return giantAlbedo(n);
    if (archetype < 5.5) return carbonAlbedo(p, sea);
    if (archetype < 6.5) return crystalAlbedo(p, sea);
    if (archetype < 7.5) return shatteredAlbedo(n, p);
    if (archetype > 8.5) return cityAlbedo(p, sea);
    return livingAlbedo(p, pgContinents(p, landScale, seaLevel), sea);
  }
  float r = lavaRidge(p);
  float m = lavaMelt(p, r);
  vec3 alb = mix(colForest, colRock, pgFbm(p * 20.0, 5) * 0.5 + 0.5);
  alb = mix(alb, colShallow, smoothstep(0.7, 0.9, r) * 0.5);
  return mix(alb, colForest * 0.5, m);
}

float clouds(vec3 n) {
  vec3 a = n;
  // a few storms curl the field
  for (int i = 0; i < 3; i++) {
    vec3 c = normalize(vec3(pgHash(seedOffset + vec3(i, 1, 0)), pgHash(seedOffset + vec3(i, 2, 0)),
                            pgHash(seedOffset + vec3(i, 3, 0))) * 2.0 - 1.0);
    float k = (pgHash(seedOffset + vec3(i, 4, 0)) > 0.5 ? 1.0 : -1.0) * (2.2 + float(i) * 0.5);
    a = pgSwirl(a, c, k * sign(c.y + 1e-3), 0.12 + 0.05 * float(i));
  }
  vec3 q = a + seedOffset;
  vec3 w = pgWarp(q * 2.1, 4);
  float lat = abs(a.y);
  float belt = 0.55 + 0.35 * exp(-pow(lat / 0.12, 2.0)) + 0.35 * exp(-pow((lat - 0.62) / 0.15, 2.0))
             - 0.25 * exp(-pow((lat - 0.33) / 0.10, 2.0));
  float base = pgFbm(vec3(q.x, q.y * 1.6, q.z) * 3.0 + w * 1.4, 8);
  float detail = pgFbm(q * 28.0 + w * 3.0, 5) * 0.18;
  float cu = smoothstep(-0.02 - 0.35 * cloudSoft, 0.26 + 0.25 * cloudSoft,
                        base + detail * (1.0 - 0.7 * cloudSoft) - (0.22 - belt * cloudCover * 0.45));
  // high streaky cirrus
  float ci = pgFbm(vec3(q.x * 2.5, q.y * 11.0, q.z * 2.5) + w * 2.5, 7);
  ci = smoothstep(0.18, 0.55, ci) * 0.45 * smoothstep(0.2, 0.6, lat + 0.2);
  return clamp((cu + ci * (1.0 - cu)) * min(cloudCover * 1.5, 1.0), 0.0, 1.0);
}

void main() {
  vec3 n = cubeMapDir(uv);

  if (pass > 1.5) {
    outColor = vec4(clouds(n), 0.0, 0.0, 1.0);
    return;
  }

  if (pass < 0.5) {
    float sea;
    vec3 alb = albedoAt(n, sea);
    outColor = vec4(sqrt(max(alb, vec3(0.0))), sea);
    return;
  }

  // Smooth worlds (no relief) keep the sphere normal and only need glow
  if (relief <= 0.0) {
    outColor = vec4(n * 0.5 + 0.5, sqrt(glowAt(n)));
    return;
  }

  // The normal from the height a texel or so either way (a sea is flat)
  float isSea, glow;
  float h = heightAndGlowAt(n, isSea, glow);
  vec3 N = n;
  if (isSea < 1.0) {
    vec3 tx = normalize(cross(n, abs(n.y) < 0.99 ? vec3(0, 1, 0) : vec3(1, 0, 0)));
    vec3 ty = cross(n, tx);
    float e = 1.5 / genSize.x;
    float f1;
    float hx = heightAt(normalize(n + tx * e), f1);
    float hy = heightAt(normalize(n + ty * e), f1);
    N = normalize(n - (tx * (hx - h) + ty * (hy - h)) / e * relief * (1.0 - isSea));
  }
  outColor = vec4(N * 0.5 + 0.5, sqrt(glow));
}
