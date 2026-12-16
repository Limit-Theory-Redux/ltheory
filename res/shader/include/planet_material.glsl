#ifndef include_planet_material
#define include_planet_material

/* -- A planet's or moon's surface material (`PlanetSurface`) ----------------------------
   Its parameters (`PlanetLook`, PlanetMaterials) and its surface's cube map (gen/planet), group 1: what
   every shader drawn with the material declares, alike, so the material's bind group serves each.
----------------------------------------------------------------------------- */

#group 1
layout(std140) uniform MaterialParams {
  vec3 colorLow;     // its palette (`PlanetLook`): lowlands, belts, the deck's shadow
  float heightMult;
  vec3 colorHigh;    // highlands, zones, the deck's swirls
  float ocean;       // the share of its surface under the sea
  vec3 colorPeak;    // peaks and bare rock, storms
  float atmoScale;   // atmosphere radius / planet radius
  vec3 oceanColor;   // the deep sea's colour
  float ice;         // how far its polar caps reach (and snow on high ground)
  vec3 cloudColor;
  float clouds;      // cloud cover
  vec3 sky;          // its air's Rayleigh scattering by colour
  float air;         // how thick its air is (0: none)
  vec3 ringNormal;   // the plane of the planet's ring (world), if it has one
  float ringInner;   // its radii (world units); ringOuter 0: no ring
  float ringOuter;
  float ringSeed;    // the ring's seed: the same structure as its shader draws
  float haze;        // its air's dust and droplets
  float relief;      // the depth of its terrain's shading
  float style;       // 0 terrain, 1 bands, 2 deck
  float bands;       // belts round a giant
  float storms;
  float cracks;      // crack lines across an icy crust
  float rays;        // bright streaks round young craters (in the map's cloud channel: no clouds with them)
  float lava;        // how much of a cracked crust's lava shows
  float lavaHeat;    // its hottest lava's temperature (K): the black body its glow is
  float volcanoes;   // the share of its volcanoes that are active (include/volcano)
  float seed;        // its surface's seed (as its map was baked with: where its volcanoes stand)
  float craters;     // its terrain's craters and maria (include/planet_height), for its detail close up
  float maria;
  float dunes;       // its sand's supply: its sand seas and dunes
  float lowlands;    // how far its continents are worn down (include/planet_height)
  float life;        // how much of its land plants cover (0..1)
  vec3 plantColor;   // theirs, close up
};
uniform samplerCube surface;

#endif
