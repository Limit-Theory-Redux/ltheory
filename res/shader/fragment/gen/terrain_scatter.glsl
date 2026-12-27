#include fragment
#include math
#include noise
#include planet_height
#include planet_climate
#include climate_place
#define PLANET_GROUND_VOLUME
#group 3
uniform sampler3D groundVolume; // gen/ground_noise (include/planet_ground)
#include planet_ground
#include planet_plants
#include terrain_grid

// What grows on one patch of a planet's terrain (`PlanetTerrain`): a tile of the scatter atlas, one texel
// per tuft of grass on an even grid over the patch (`kTufts` a side), each moved off its grid point by a
// hash. Each texel:
//   xyz  the tuft's foot relative to the patch's centre on the sphere (planet frame), in units of the grid's
//        step over the cube's face (`patchRect.z`);
//   w    its height (metres, under 1) plus its tint (0..99: green to yellow, as the ground's plants are tinted) plus
//        100 times the sky's share its ground sees (0..31, gen/terrain_sky; less what the wood over it hides) plus 3200
//        times the wood's crowns over it (0..15, `woodsAlike`). No height where the ground is not plants
//        (include/planet_ground's layers). Below 0 where the year's snow lies round it.
// The foot lies on the patch's own ground: on the triangle of its grid (`PlanetTerrain`: a quad is split from its first
// corner to its last) the tuft stands over, so the grass stands on the mesh drawn.

#group 2
layout(std140) uniform Params {
  vec4 face;       // x: the face (0..5); y, z: the scatter tile's first texel; w: the tufts a side
  vec4 patchRect;  // x, y: the grid's first vertex over the face (-1..1); z: the step between vertices; w: n
  vec4 tile;       // x, y: the patch's tile's first texel in the terrain atlas (its border included)
  vec4 relief;     // x: planet radii per unit of height; y: the planet's radius (metres); z: the altitude the
                   // ground stops at (the sea's level; the atlas keeps the sea floor beneath it)
  vec4 centreHi;   // xyz: the patch's centre on the sphere (unit), `PlanetPoint`'s high part
  vec4 centreLo;   // xyz: and the rest
  float seed;      // the planet's surface
  float plants;    // how much of its land plants cover where warm and wet enough (0..1)
  float ice;       // how far its polar caps reach (0..1; the snow line's latitude)
  float hasClimate;    // 1 once its climate map is given (`climate`, as its material's), else 0
  float climateRelief; // m of height per unit of its surface map's (`ClimateMap.relief`)
  float season;        // 0..1 of its year, its climate's
  float dunes;         // its sand's supply (`PlanetSurface.dunes`): no plants on its sand seas' dunes
  float earthRadii;    // its radius in Earth radii (`PlanetSurface.size`)
};

#group 3
uniform sampler2D terrainAtlas;
uniform samplerCube climate;  // its climate map (`ClimateMap.cubes`), a texel a cell

const int kBorder = 2;

// The sky's share (0..1) the ground sees at vertex `ij` of the patch.
float skyAt(ivec2 ij) {
  return terrainSkyShare(texelFetch(terrainAtlas, ivec2(tile.xy) + ij + ivec2(kBorder), 0).y);
}

// The ground's altitude (planet radii) at vertex `ij` of the patch.
float altitudeAt(ivec2 ij) {
  return max(texelFetch(terrainAtlas, ivec2(tile.xy) + ij + ivec2(kBorder), 0).x, relief.z);
}

void main() {
  int tufts = int(face.w);
  ivec2 t = ivec2(gl_FragCoord.xy) - ivec2(face.yz);
  float n = patchRect.w;
  // The tuft's place over the grid (vertices), its cell's centre moved by a hash within it.
  vec3 jitter = cellHash(vec3(vec2(t), seed * 977.0), 1301u);
  vec2 g = (vec2(t) + 0.15 + 0.7 * jitter.xy) * (n / float(tufts));
  ivec2 i0 = ivec2(min(floor(g), vec2(n - 1.0)));
  vec2 f = g - vec2(i0);
  float a00 = altitudeAt(i0), a10 = altitudeAt(i0 + ivec2(1, 0));
  float a01 = altitudeAt(i0 + ivec2(0, 1)), a11 = altitudeAt(i0 + ivec2(1, 1));
  float alt = f.x > f.y ? a00 + f.x * (a10 - a00) + f.y * (a11 - a10) : a00 + f.y * (a01 - a00) + f.x * (a11 - a01);
  // Its direction's offset from the centre's, between the two vertices' (as exact as the step).
  vec3 dir00, dir11;
  vec3 d00 = terrainOffset(int(face.x), patchRect.xy, patchRect.z, n, i0, dir00);
  vec3 d11 = terrainOffset(int(face.x), patchRect.xy, patchRect.z, n, i0 + ivec2(1, 1), dir11);
  vec3 d10, d01, dirIgnored;
  d10 = terrainOffset(int(face.x), patchRect.xy, patchRect.z, n, i0 + ivec2(1, 0), dirIgnored);
  d01 = terrainOffset(int(face.x), patchRect.xy, patchRect.z, n, i0 + ivec2(0, 1), dirIgnored);
  vec3 d = mix(mix(d00, d10, f.x), mix(d01, d11, f.x), f.y);
  vec3 dir = normalize(centreHi.xyz + centreLo.xyz + d);
  vec3 foot = d + dir * alt;

  // The ground there: its height (0.5 the sea's level), its rise over its run (the vertices' altitudes),
  // and its patches, as include/planet_ground has them.
  float h = alt / relief.x + 0.5;
  float spacing = patchRect.z;
  // The vertices' true distance over the sphere (the grid's step is over the cube's face).
  float run = length(d10 - d00);
  vec2 grad = vec2(mix(a10 - a00, a11 - a01, f.y), mix(a01 - a00, a11 - a10, f.x)) / run;
  float steep = length(grad);
  float radiusM = relief.y;
  PlanetPoint pp = PlanetPoint(centreHi.xyz, centreLo.xyz + d);
  uint salt = uint(seed * 65535.0) + 1200u;
  float m1 = groundNoiseValue(pp, 9.0, radiusM, 0.0, salt + 1u);
  float patchy = 0.6 * groundNoiseValue(pp, 40.0, radiusM, 0.0, salt) + 0.4 * m1;
  float rough = groundNoiseValue(pp, 2.2, radiusM, 0.0, salt + 2u);
  // Plants where its climate is warm and wet enough, as its material has them (include/planet_surface).
  PlanetSurface sand = PlanetSurface(seed, 0.0, 0.0, 0.0, 0.0, dunes, 0.0, earthRadii, 0.0);
  float cover = plants * (1.0 - planetSandCover(dir, h, sand));
  float snowM = 0.0, wood = 0.0, open = 1.0;
  if (hasClimate > 0.5) {
    PlanetClimate cl = planetClimate(texture(climate, climatePlace(dir)), (h - 0.5) * climateRelief, season);
    cover *= plantCover(cl, clamp(patchy, -1.0, 1.0));
    // Little grass under closed woods.
    float known;
    float chance = woodsChance(pp, radiusM, 0.0, seed, known);
    Woods w = woodsAt(cl, chance, known, steep, 0.0);
    cover *= 1.0 - 0.75 * smoothstep(0.35, 0.8, w.trees);
    wood = woodsAlike(w.trees * plants, w.height, w.crown);
    open = woodsLight(w.trees * plants, w.height, w.crown, 1.0).y;
    snowM = snowPack(cl, climateJitter(dir, 0.5)).depth * snowHeld(steep);
  }
  GroundLayers l = groundLayers(h, steep, patchy, rough, cover, groundSnowLine(dir.y, ice));
  // Taller where it is thick, a little by chance; none where plants are few.
  float height = l.plants * (0.18 + 0.32 * smoothstep(-0.3, 0.6, patchy)) * (0.7 + 0.6 * jitter.z);
  height *= smoothstep(0.25, 0.6, l.plants);
  // As much of it as stands out of the snow lying there (the ground's own, include/planet_surface).
  height = max(height - snowM, 0.0);
  if (height < 0.03) height = 0.0;
  float tint = floor(saturate(0.5 + 0.5 * m1) * 99.0);
  // None in a lake or a river, nor on its wet edge.
  ivec2 w0 = ivec2(tile.xy) + i0 + ivec2(round(f)) + ivec2(kBorder);
  if (terrainWaterM(texelFetch(terrainAtlas, w0, 0).y) > -0.3) height = 0.0;
  float seen = mix(mix(skyAt(i0), skyAt(i0 + ivec2(1, 0)), f.x),
                   mix(skyAt(i0 + ivec2(0, 1)), skyAt(i0 + ivec2(1, 1)), f.x), f.y);
  float held = 3200.0 * floor(15.0 * wood + 0.5) + 100.0 * floor(31.0 * seen * open + 0.5) + tint + min(height, 0.99);
  // Snow deep enough to hide most of the ground between the blades.
  outColor = vec4(foot / spacing, snowM > 0.05 ? -held : held);
}
