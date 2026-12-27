#include fragment
#include math
#include noise
#include planet_height
#include planet_climate
#include climate_place
#include planet_ground
#include planet_detail
#include terrain_grid

// The trees or the shrubs on one patch of a planet's terrain (`TerrainTrees`): a tile of the atlas the rocks have
// too, one texel per cell of an even grid over the patch, each cell holding one or none (include/terrain_tree_shape
// has a texel's parts). They stand where its woods are (include/planet_plants), as many as cover the ground as much
// as those do: with crowns of area A at chance over the ground, `n` of them a square metre cover 1 - exp(-n A).
// Round the patch's own cells lies a border of its neighbours', each placed on that neighbour's own ground, so that
// both patches have the same trees there.

#group 2
layout(std140) uniform Params {
  vec4 face;       // x: the face (0..5); y, z: the tile's first texel; w: the patch's cells a side
  vec4 patchRect;  // x, y: the grid's first vertex over the face (-1..1); z: the step between vertices; w: n
  vec4 tile;       // x, y: the patch's tile's first texel in the terrain atlas (its border included)
  vec4 relief;     // x: planet radii per unit of height; y: the planet's radius (metres); z: the altitude the
                   // ground stops at (the sea's level)
  vec4 centreHi;   // xyz: the patch's centre on the sphere (unit), `PlanetPoint`'s high part
  vec4 centreLo;   // xyz: and the rest
  vec4 place;      // x, y: the patch's place over the face (wrapped to 4096 patches); z: its salt; w: where that
                   // wraps, or the face ends
  vec4 weather;    // z: its climate map's m of height a unit; w: season
  float seed;      // the planet's surface (`PlanetSurface`)
  float ocean;
  float dunes;
  float earthRadii;
  float plants;    // how much of its land plants cover where warm and wet enough (0..1)
  float shrubs;    // 0: its trees, 1: its shrubs
  float border;    // the cells of its neighbours' round its own
  vec4 around[9];  // the tiles of the patches round it, itself the middle one: x, y as `tile`'s; z: 0 for one not made
};

#group 3
uniform sampler2D terrainAtlas;
uniform samplerCube climate;  // its climate map (`ClimateMap.cubes`), a texel a cell
uniform sampler2D drainage;   // each drainage cell's channel (PlanetChannelMap; include/planet_channels)

#include planet_channels
#include planet_plants

const int kBorder = 2;  // the terrain atlas's

// Vertex `ij` of the patch whose tile starts at `from`.
ivec2 texelOf(ivec2 from, ivec2 ij) {
  return from + clamp(ij, ivec2(-kBorder), ivec2(int(patchRect.w) + kBorder)) + ivec2(kBorder);
}

float altitudeAt(ivec2 from, ivec2 ij) {
  return texelFetch(terrainAtlas, texelOf(from, ij), 0).x;
}

// How deep vertex `ij` lies under a lake or a river (metres; below 0 how far over it).
float waterAt(ivec2 from, ivec2 ij) {
  return terrainWaterM(texelFetch(terrainAtlas, texelOf(from, ij), 0).y);
}

void main() {
  outColor = vec4(0.0);
  int cells = int(face.w);
  ivec2 t = ivec2(gl_FragCoord.xy) - ivec2(face.yz) - ivec2(int(border));
  vec2 patchAt = place.xy + floor(vec2(t) / float(cells));
  if (any(lessThan(patchAt, vec2(0.0))) || any(greaterThanEqual(patchAt, vec2(place.w)))) return;
  float n = patchRect.w;
  vec3 id = vec3(place.xy * float(cells) + vec2(t), place.z);
  uint salt = uint(seed * 65535.0) + 2600u + uint(shrubs + 0.5);
  vec3 where = cellHash(id, salt), chance = cellHash(id, salt + 100u);
  vec2 at = 0.1 + 0.8 * where.xy;
  // The patch the cell lies on, and which of its cells it is; past a neighbour not made yet, this one's edge.
  ivec2 beside = ivec2(floor(vec2(t) / float(cells)));
  vec4 on = around[beside.x + 1 + 3 * (beside.y + 1)];
  if (on.z < 0.5) {
    beside = ivec2(0);
    on = tile;
  }
  ivec2 from = ivec2(on.xy), c0 = t - beside * cells, shift = beside * int(n);
  vec2 g = (vec2(c0) + at) * (n / float(cells));
  ivec2 i0 = ivec2(floor(g));
  vec2 f = g - vec2(i0);
  vec3 unused;
  vec3 d00 = terrainOffset(int(face.x), patchRect.xy, patchRect.z, n, shift + i0, unused);
  vec3 d10 = terrainOffset(int(face.x), patchRect.xy, patchRect.z, n, shift + i0 + ivec2(1, 0), unused);
  vec3 d01 = terrainOffset(int(face.x), patchRect.xy, patchRect.z, n, shift + i0 + ivec2(0, 1), unused);
  vec3 d11 = terrainOffset(int(face.x), patchRect.xy, patchRect.z, n, shift + i0 + ivec2(1, 1), unused);
  vec3 d = mix(mix(d00, d10, f.x), mix(d01, d11, f.x), f.y);
  float alt = mix(mix(altitudeAt(from, i0), altitudeAt(from, i0 + ivec2(1, 0)), f.x),
                  mix(altitudeAt(from, i0 + ivec2(0, 1)), altitudeAt(from, i0 + ivec2(1, 1)), f.x), f.y);
  // None in the sea or just over it, in a lake or a river, or on the edge its water keeps wet.
  if ((alt - relief.z) * relief.y < 1.5) return;
  float waterM = mix(mix(waterAt(from, i0), waterAt(from, i0 + ivec2(1, 0)), f.x),
                     mix(waterAt(from, i0 + ivec2(0, 1)), waterAt(from, i0 + ivec2(1, 1)), f.x), f.y);
  if (waterM > -0.7) return;
  float run = length(d10 - d00);
  ivec2 mid = ivec2(c0.x <= 0 ? 0 : c0.x >= cells - 1 ? int(n) : i0.x,
                    c0.y <= 0 ? 0 : c0.y >= cells - 1 ? int(n) : i0.y);
  vec2 grad = vec2(altitudeAt(from, mid + ivec2(2, 0)) - altitudeAt(from, mid - ivec2(2, 0)),
                   altitudeAt(from, mid + ivec2(0, 2)) - altitudeAt(from, mid - ivec2(0, 2))) / (4.0 * run);
  float steep = length(grad);
  vec3 dir = normalize(centreHi.xyz + centreLo.xyz + d);
  PlanetPoint pp = PlanetPoint(centreHi.xyz, centreLo.xyz + d);
  float h = alt / relief.x + 0.5;

  PlanetClimate c = planetClimate(texture(climate, climatePlace(dir)), (h - 0.5) * weather.z, weather.w);
  ChannelRiver river = planetRiver(pp);
  float known;
  float broad = woodsChance(pp, relief.y, 0.0, seed, known);
  Woods w = woodsAt(c, broad, known, steep, woodsDamp(river.wide, river.beside, river.bed, 0.0));
  PlanetSurface s = PlanetSurface(seed, ocean, 0.0, 0.0, 0.0, dunes, 0.0, earthRadii, 0.0);
  float grows = plants * (1.0 - planetSandCover(dir, h, s)) * (river.bed > 0.0 && river.beside < 0.0 ? 0.1 : 1.0);
  float side = run * relief.y * n / float(cells);

  TreeKind tree = TreeKind(kTreeBush, 0.0, w.trees, 0.0);
  // Smaller and larger ones: most near the wood's own height, a few well under it.
  float height = w.height * mix(0.62, 1.2, sqrt(where.z));
  float cover = w.trees * grows;
  // Open woods stand in clumps.
  float clumps = placeNoiseValue(pp, 70.0, relief.y, 0.0, salt + 7u);
  if (shrubs > 0.5) {
    height = mix(0.6, 2.2, where.z * where.z);
    cover = w.shrubs * grows * (1.0 - w.trees) * mix(0.3, 1.7, smoothstep(-0.4, 0.4, clumps));
    // And a wood's undergrowth, in its gaps.
    float tufts = groundNoiseValue(pp, 14.0, relief.y, 0.0, salt + 8u);
    float under = 0.42 * grows * w.trees * (1.0 - 0.6 * w.conifer)
                * (0.12 + 0.88 * smoothstep(-0.35, 0.4, clumps + 0.7 * tufts));
    // Ferns mostly, where it is damp enough.
    bool fern = chance.y * (cover + under) < under * smoothstep(0.7, 1.2, w.water);
    tree.kind = fern ? kTreeFern : chance.z < smoothstep(0.9, 0.35, w.water) ? kTreeScrub : kTreeBush;
    if (fern) height = mix(0.5, 1.2, where.z);
    cover += under;
  } else {
    cover *= mix(mix(0.25, 1.75, smoothstep(-0.35, 0.35, clumps)), 1.0, smoothstep(0.35, 0.7, w.trees));
    // Pines on the drier of the cold ground; high crowns over warm wet forests.
    tree.kind = chance.y < w.conifer ? (chance.z < 0.15 + 0.6 * smoothstep(1.3, 0.6, w.water) ? kTreePine : kTreeSpruce)
              : chance.z < w.umbrella ? kTreeUmbrella
              : chance.z < 0.8 * smoothstep(21.0, 27.0, w.height) ? kTreeTall : kTreeBroad;
  }
  float wide = treeCrown(tree.kind, height).x;
  float area = 0.85 * PI * wide * wide;
  if (chance.x >= -log(1.0 - min(cover, 0.97)) * side * side / area) return;
  if (!treeNeedles(tree.kind)) {
    // Each turns in its own time.
    float own = cellHash(id, salt + 200u).x;
    tree.shed = 0.5 * smoothstep(0.8 * own, 0.8 * own + 0.4, 1.2 * w.autumn) + 0.5 * w.bare;
  }
  float snow = ocean > 0.0 ? snowPack(c, climateJitter(dir, 0.5)).depth * snowHeld(steep) : 0.0;
  if (snow > 0.6 * height) return;  // buried
  tree.snow = snow / (snow + 0.5);
  outColor = vec4(at, height, treePack(tree));
}
