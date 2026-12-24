#include fragment
#include math
#include noise
#include planet_height
#include planet_climate
#include climate_place
#include planet_ground
#include planet_detail
#include lava_field
#include terrain_grid

// The loose rocks of one size range on one patch of a planet's terrain (`TerrainRocks`): a tile of the rock
// atlas, one texel per cell of an even grid over the patch, each cell holding a rock or none. Each texel:
//   xy  the rock's place in its cell (0..1);
//   z   its size (metres across), 0 for no rock;
//   w   the snow lying there: its depth (metres) over itself and half a metre (0..1).
// Its height is not kept: it stands on whatever patch is drawn there (include/terrain_rock).
// Round the patch's own cells lies a border of one more, its neighbours' rocks, whose shade falls on this patch: a
// rock is found from its cell's place over the face alone, but for the ground there, taken near the edge the two
// patches share. The border is empty past the face's edge and where the patches' places wrap.
//
// How many of each size, after counts on Mars and the Moon (Golombek and Rapp 1997; Golombek et al. 2021): the
// share of the ground under rocks of `D` metres and more is k exp(-q D) with q = 1.79 + 0.152 / k. `k` is the
// share under rocks of every size: a few hundredths on a plain, a third on a crater's rim. So the number of rocks
// of `D` a square metre is k q exp(-q D) / (pi D^2 / 4).

#group 2
layout(std140) uniform Params {
  vec4 face;       // x: the face (0..5); y, z: the tile's first texel; w: the patch's cells a side
  vec4 patchRect;  // x, y: the grid's first vertex over the face (-1..1); z: the step between vertices; w: n
  vec4 tile;       // x, y: the patch's tile's first texel in the terrain atlas (its border included)
  vec4 relief;     // x: planet radii per unit of height; y: the planet's radius (metres); z: the altitude the
                   // ground stops at (the sea's level)
  vec4 centreHi;   // xyz: the patch's centre on the sphere (unit), `PlanetPoint`'s high part
  vec4 centreLo;   // xyz: and the rest
  vec4 sizes;      // x, y: the least and the most size (metres); z, w: k on plain ground and on the roughest
  vec4 place;      // x, y: the patch's place over the face (wrapped to 4096 patches); z: its salt; w: where that
                   // wraps, or the face ends
  vec4 weather;    // x: how far the polar caps reach; y: 1 with a climate map; z: its m of height a unit; w: season
  float seed;      // the planet's surface (`PlanetSurface`)
  float ocean;
  float craters;
  float maria;
  float volcanoes;
  float dunes;
  float lowlands;
  float earthRadii;
  float lava;      // how much of a lava world's crust is molten
};

#group 3
uniform sampler2D terrainAtlas;
uniform samplerCube climate;  // its climate map (`ClimateMap.cubes`), a texel a cell

const int kBorder = 2;      // the terrain atlas's
const int kRockBorder = 1;  // the rock atlas's
const int kTries = 4;

float altitudeAt(ivec2 ij) {
  ij = clamp(ij, ivec2(-kBorder), ivec2(int(patchRect.w) + kBorder));
  return texelFetch(terrainAtlas, ivec2(tile.xy) + ij + ivec2(kBorder), 0).x;
}

// How deep vertex `ij` lies under a lake, a river or lava (metres; below 0 how far over it).
float waterAt(ivec2 ij) {
  ij = clamp(ij, ivec2(-kBorder), ivec2(int(patchRect.w) + kBorder));
  return terrainWaterM(texelFetch(terrainAtlas, ivec2(tile.xy) + ij + ivec2(kBorder), 0).y);
}

// The share of the ground under rocks (`k`) at `pp`, of height `h`, rising `steep` over its run: many on the
// scree below cliffs and in blocky country, few on open plains, fewer still on a beach, hardly any under sand, none
// on sheer walls or on molten lava, whose shore lies `shoreM` metres off (below 0 within it).
float rockShare(PlanetPoint pp, vec3 dir, float h, float steep, float shoreM, PlanetSurface s) {
  uint salt = uint(seed * 65535.0) + 2100u;
  float broad = groundNoiseValue(pp, 700.0, relief.y, 0.0, salt);
  float patchy = groundNoiseValue(pp, 45.0, relief.y, 0.0, salt + 1u);
  float close = groundNoiseValue(pp, 6.0, relief.y, 0.0, salt + 2u);
  float scree = smoothstep(0.25, 0.5, steep);
  float blocky = smoothstep(0.15, 0.7, broad + 0.35 * patchy);
  float k = mix(sizes.z, sizes.w, saturate(scree + 0.6 * blocky));
  // They lie in clusters and lines, with bare ground between.
  k *= mix(0.15, 1.8, smoothstep(-0.5, 0.6, patchy + 0.5 * close));
  // Loose rock rests on slopes up to about 35 degrees.
  k *= 1.0 - smoothstep(0.55, 0.8, steep);
  k *= 1.0 - 0.98 * planetErg(dir, h, planetSeedOffset(s.seed), s);
  if (ocean > 0.0) k *= mix(0.25, 1.0, smoothstep(0.5005, 0.503, h));
  if (lava > 0.0) {
    // The lava as the ground close up shows it (include/planet_surface), its ragged edge too; the crust just beside
    // it is too young to have broken up.
    k *= smoothstep(0.0, 60.0, shoreM + 0.25 * rockDetail(dir, 160.0, 0.0, 11u).x * relief.y);
  }
  return k;
}

void main() {
  outColor = vec4(0.0);
  int cells = int(face.w);
  ivec2 t = ivec2(gl_FragCoord.xy) - ivec2(face.yz) - ivec2(kRockBorder);
  vec2 patchAt = place.xy + floor(vec2(t) / float(cells));
  if (any(lessThan(patchAt, vec2(0.0))) || any(greaterThanEqual(patchAt, vec2(place.w)))) return;
  float n = patchRect.w;
  vec3 id = vec3(place.xy * float(cells) + vec2(t), place.z);
  uint salt = uint(seed * 65535.0) + 2200u + uint(cells);
  // The rock's place over the grid (vertices), anywhere in its cell but its edges.
  vec3 where = cellHash(id, salt);
  vec2 at = 0.1 + 0.8 * where.xy;
  vec2 g = (vec2(t) + at) * (n / float(cells));
  ivec2 i0 = ivec2(floor(g));
  vec2 f = g - vec2(i0);
  vec3 unused;
  vec3 d00 = terrainOffset(int(face.x), patchRect.xy, patchRect.z, n, i0, unused);
  vec3 d10 = terrainOffset(int(face.x), patchRect.xy, patchRect.z, n, i0 + ivec2(1, 0), unused);
  vec3 d01 = terrainOffset(int(face.x), patchRect.xy, patchRect.z, n, i0 + ivec2(0, 1), unused);
  vec3 d11 = terrainOffset(int(face.x), patchRect.xy, patchRect.z, n, i0 + ivec2(1, 1), unused);
  vec3 d = mix(mix(d00, d10, f.x), mix(d01, d11, f.x), f.y);
  float alt = mix(mix(altitudeAt(i0), altitudeAt(i0 + ivec2(1, 0)), f.x),
                  mix(altitudeAt(i0 + ivec2(0, 1)), altitudeAt(i0 + ivec2(1, 1)), f.x), f.y);
  if (alt <= relief.z) return;
  // None in a lake, a river or lava.
  float waterM = mix(mix(waterAt(i0), waterAt(i0 + ivec2(1, 0)), f.x),
                     mix(waterAt(i0 + ivec2(0, 1)), waterAt(i0 + ivec2(1, 1)), f.x), f.y);
  if (waterM > 0.0) return;
  // The ground's rise over its run, across four of the grid's steps: in the cells on either side of an edge, those
  // round the edge, which the tiles of both its patches hold.
  float run = length(d10 - d00);
  ivec2 mid = ivec2(t.x <= 0 ? 0 : t.x >= cells - 1 ? int(n) : i0.x, t.y <= 0 ? 0 : t.y >= cells - 1 ? int(n) : i0.y);
  vec2 grad = vec2(altitudeAt(mid + ivec2(2, 0)) - altitudeAt(mid - ivec2(2, 0)),
                   altitudeAt(mid + ivec2(0, 2)) - altitudeAt(mid - ivec2(0, 2))) / (4.0 * run);
  vec3 dir = normalize(centreHi.xyz + centreLo.xyz + d);
  PlanetPoint pp = PlanetPoint(centreHi.xyz, centreLo.xyz + d);
  PlanetSurface s = PlanetSurface(seed, ocean, craters, maria, volcanoes, dunes, lowlands, earthRadii,
                                  0.0);
  float h = alt / relief.x + 0.5;
  float k = rockShare(pp, dir, h, length(grad), -max(waterM, (relief.z - alt) * relief.y) / kLavaShoreSlope, s);
  if (k < 1e-4) return;

  // The rocks the cell should hold: drawn as if their number fell with the square of their size alone, each then
  // kept by the law's exponential. The largest kept stands for the cell.
  float q = 1.79 + 0.152 / k;
  float side = run * relief.y * n / float(cells);
  float least = 1.0 / sizes.x, most = 1.0 / sizes.y;
  float expected = k * q * (4.0 / PI) * exp(-q * sizes.x) * (least - most) * side * side;
  float size = 0.0;
  for (int i = 0; i < kTries; ++i) {
    vec3 r = cellHash(id, salt + 100u * uint(i + 1));
    float across = 1.0 / mix(least, most, r.y);
    if (r.x < expected / float(kTries) && r.z < exp(-q * (across - sizes.x))) size = max(size, across);
  }
  if (size <= 0.0) return;

  float snow = 0.0;  // metres
  if (weather.y > 0.5 && ocean > 0.0) {
    PlanetClimate cl = planetClimate(texture(climate, climatePlace(dir)), (h - 0.5) * weather.z, weather.w);
    snow = snowPack(cl, climateJitter(dir, 0.5)).depth;
  } else if (weather.x > 0.0) {
    // As the ground's (include/planet_surface): the polar caps, and above the snow line where seas give it water.
    float edge = 1.0 - weather.x;
    float line = groundSnowLine(dir.y, weather.x);
    snow = 0.7 * max(smoothstep(edge - 0.03, edge + 0.05, abs(dir.y) + 0.9 * weather.x * max(h - 0.5, 0.0)),
                     smoothstep(line - 0.01, line + 0.015, h) * smoothstep(0.0, 0.1, ocean));
  }
  snow *= snowHeld(length(grad));
  if (snow > 0.7 * size) return;  // buried
  outColor = vec4(at, size, snow / (snow + 0.5));
}
