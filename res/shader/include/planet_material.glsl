#ifndef include_planet_material
#define include_planet_material

/* -- A planet's or moon's surface material (`PlanetSurface`) ----------------------------
   Its parameters (`PlanetLook`, PlanetMaterials) and its surface's cube map (gen/planet), group 1: what
   every shader drawn with the material declares, alike, so the material's bind group serves each; and the
   light its sky casts, which its ground and what grows on it share. Needs `scattering2` first.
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
  float earthRadii;  // its radius in Earth radii: its detail's sizes in metres (`PlanetSurface.size`)
  float plants;      // how much of its land plants cover where warm and wet enough (0..1)
  vec3 plantColor;   // theirs, close up
  float cities;      // its settlements' records in `cityData` (include/city_lights); 0 none
  float roads;       // the highways' records after them
  vec3 dryColor;     // a world with plants: its bare ground where too dry or too cold for them
  float hasClimate;  // 1 once its climate map is given (`climate`: `PlanetClimate`)
  float climateRelief; // m of height per unit of its surface map's (`ClimateMap.relief`)
  float season;      // 0..1 of its year from its northern spring equinox, its climate's
  float ringDepth;   // its ring's densest zones' optical depth (RingOptics: a dense ring's ~3, a faint one's far less)
  float ringAlbedo;  // its ring's particles' albedo: how much of its light they scatter on (RingOptics)
  vec3 weatherOften; // how often it rains, blows dust and lies under mist (include/planet_weather; 1 the usual)
  float drained;     // 1 with a drainage map (`PlanetChannelMap`): its lakes and rivers in its surface map's w
  vec4 weatherTurn;  // how far its weather's layers have turned: the first's cosine and sine, the second's
  float eyeGroundM;  // the terrain's height under the eye (metres over its sea), which its haze lies over
  float beds;        // how far its bare rock shows its beds (0..1; include/ground_marks)
  float pebbles;     // the share of its bare plains pebbles pave (0..1)
  float cloudDepth;  // how thick its clouds are against an Earth's (`PlanetLook.cloudDepth`)
  // Its sky's light on its level ground (gen/planet_sky_light, `PlanetMaterials`) at five heights of its star:
  // rgb the light, w the sine of the star's elevation, rising from the first to the last; all 0 until made.
  vec4 skyLight0;
  vec4 skyLight1;
  vec4 skyLight2;
  vec4 skyLight3;
  vec4 skyLight4;
};
uniform samplerCube surface;
uniform samplerCube climate;      // its climate map (`ClimateMap.cubes`), a texel a cell
uniform sampler3D cloudNoise;     // its clouds' shape close up (gen/cloud_noise)
uniform sampler2D cityLights;  // its settlements' light maps (include/city_lights), a tile each
uniform sampler2D cityData;   // its settlements (include/city_lights), read texel by texel

// Albedo to the light the planet's pixels are drawn at, under its star's full light.
const float kExposure = 1.5;

// Its sky's light on its level ground with its star at the sine `mu` of its elevation: between the two of its
// five heights (`skyLight0` to `skyLight4`) round it, as far as the last.
vec3 planetSkyLight(float mu) {
  vec4 a = skyLight0, b = skyLight1;
  if (mu > skyLight1.w) { a = skyLight1; b = skyLight2; }
  if (mu > skyLight2.w) { a = skyLight2; b = skyLight3; }
  if (mu > skyLight3.w) { a = skyLight3; b = skyLight4; }
  return mix(a.rgb, b.rgb, clamp((mu - a.w) / max(b.w - a.w, 1e-4), 0.0, 1.0));
}

// Its sky's light on level ground, as a share of its star's light at `kExposure`, with the star at the sine `mu` of
// its elevation: it fades after sunset with the air still lit overhead. Until its sky's light is made
// (`skyLight4.w` 0), an estimate from the star's light the air lets through (`beamT`).
vec3 planetSkyShare(float mu, vec3 beamT) {
  if (skyLight4.w > 0.0) return planetSkyLight(mu) * smoothstep(-0.1, 0.0, mu) / kExposure;
  vec3 tint = kRayleigh * sky / max(kRayleigh.z * max(sky.z, 1e-3), 1e-3);
  return beamT * tint * (0.12 * min(air, 1.0) * smoothstep(-0.1, 0.25, mu));
}

#endif
