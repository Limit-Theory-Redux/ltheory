#include fragment
#include math
#include noise
#include planet_height
#include terrain_grid

// One patch of a planet's terrain mesh (`PlanetTerrain`): a tile of the terrain atlas, one texel per
// vertex of an (n + 1) x (n + 1) grid over a square of one cube face (include/terrain_grid), with a border
// of `relief.y` texels round it (the atlas's 2: what the vertex stage's normals and morph read past the patch's
// edge; more where gen/terrain_sky reads further).
// Each texel:
//   x  the ground's altitude at the vertex (planet radii above the sphere: include/planet_height) for the
//      patch's own footprint, the sea floor's where it lies below the sea (its readers stop the ground at
//      the sea's level: the water's depth is the difference);
//   y  how far it moves (planet radii) when the patch's parent footprint shows it (the parent's detail),
//      what the vertex morphs toward.
// A lake's or a river's surface stands in for the ground under it; beside each texel (`outWater`) lies how deep its
// water is (metres; below 0 how far the ground stands over it, `kDryM` for no water near).
// The detail is found from the patch's centre and the small offset from it (`PlanetPoint`): as precise on
// the finest patch as on the coarsest.

#group 2
layout(std140) uniform Params {
  vec4 face;       // x: the face (0..5, include/terrain_grid); y, z: the tile's first texel in the atlas
  vec4 patchRect;  // x, y: the grid's first vertex over the face (-1..1); z: the step between vertices; w: n
  vec4 relief;     // x: planet radii per unit of height; y: the border's texels; z: the patch's footprint
                   // (radians); w: its parent's
  vec4 centreHi;   // xyz: the patch's centre on the sphere (unit) as `PlanetPoint` holds it: its high part
  vec4 centreLo;   // xyz: and the rest
  float seed;      // the planet's surface (`PlanetSurface`)
  float ocean;
  float craters;
  float maria;
  float volcanoes;
  float dunes;
  float lowlands;
  float earthRadii; // its radius in Earth radii (its detail's sizes in metres, `PlanetSurface.size`)
  float lava;      // how much of its lava shows
  float carve;     // 1: carve the drainage's valleys (`drainage`), 0: the ground as it stands
};

#group 3
uniform sampler2D drainage;  // each drainage cell's channel (PlanetChannelMap; include/planet_channels)

#include planet_channels

layout(location = 1) out vec4 outWater;

const float kDryM = -200.0;

// The terrain's altitude (planet radii above the sphere) at `p` for footprint `foot`, and with the
// band between it and `coarseFoot` taken away: x fine, y coarse; `waterM` the water over it (`outWater`).
vec2 altitudes(PlanetPoint pp, PlanetSurface s, float foot, float coarseFoot, out float waterM) {
  vec2 coarser;
  float h = planetBaseHeight(pp, s, vec2(foot, coarseFoot), coarser).x;
  float plain;
  ChannelLake lake;
  ChannelRiver river;
  h = planetChanneled(h, pp, carve, plain, lake, river);
  float keep = 1.0 - plain;
  float detail = planetDetailBand(pp, h, foot, 1e30, s);
  float fine = h + keep * (detail + coarser.x);
  float coarse = h + keep * (detail - planetDetailBand(pp, h, foot, coarseFoot, s) + coarser.y);
  float metres = relief.x * earthRadii * 6.371e6;  // a unit of `h`'s
  waterM = kDryM;
  if (carve > 0.0) {
    fine = channelPlaya(channelRimDetail(h, fine - h, lake, plain), lake);
    coarse = channelPlaya(channelRimDetail(h, coarse - h, lake, plain), lake);
    float depth = channelLakeDepth(fine, lake);
    if (depth > -1.0) waterM = max(depth * metres, kDryM);
    // A river on a patch fine enough to hold its banks: its surface lies a little below the floor its valley
    // carries it over, its bed under that.
    float show = 1.0 - smoothstep(0.2, 0.5, foot / max(river.wide, 1e-12));
    if (river.wide > 0.0 && show > 0.0 && depth <= 0.0) {
      float wideM = river.wide * earthRadii * 6.371e6, outM = river.outside * earthRadii * 6.371e6;
      float dropM = min(0.02 * wideM, 3.0) * show;
      float down = dropM * (1.0 - smoothstep(0.0, 6.0 * dropM + 1e-3, outM));
      fine -= down / metres;
      if (outM < 0.0) waterM = 0.02 * wideM * smoothstep(0.0, 0.4 * wideM, -outM) + 0.01;
    }
    if (depth > 0.0) fine = lake.level;
    if (channelLakeDepth(coarse, lake) > 0.0) coarse = lake.level;
  }
  // Lava lies as a lake does, level in a caldera; its depth beside it, as its shores slope.
  if (s.lava > 0.0) {
    LavaPlace molten = planetLava(pp, s);
    fine = lavaGround(fine, h, molten);
    coarse = lavaGround(coarse, h, molten);
    waterM = max(waterM, -kLavaShoreSlope * min(molten.flow, molten.pool) * earthRadii * 6.371e6);
  }
  return (vec2(fine, coarse) - 0.5) * relief.x;
}

void main() {
  int n = int(patchRect.w);
  ivec2 ij = ivec2(gl_FragCoord.xy) - ivec2(face.yz) - ivec2(int(relief.y + 0.5));
  vec3 p;
  vec3 d = terrainOffset(int(face.x), patchRect.xy, patchRect.z, patchRect.w, ij, p);
  PlanetSurface s = PlanetSurface(seed, ocean, craters, maria, volcanoes, dunes, lowlands, earthRadii,
                                  lava);
  // The detail from the centre and the small offset from it: precise on any patch, however fine.
  float waterM;
  vec2 a = altitudes(PlanetPoint(centreHi.xyz, centreLo.xyz + d), s, relief.z, relief.w, waterM);
  outColor = vec4(a.x, a.y - a.x, 0.0, 0.0);
  outWater = vec4(waterM);
}
