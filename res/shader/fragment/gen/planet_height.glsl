#include fragment
#include math
#include noise
#include planet_height

// A planet's heights over a patch of one face of its cube (`PlanetHeight`), one texel each:
//   x  the surface's height for the footprint `foot` (include/planet_height: 0.5 the sea's level)
//   y  the terrain's height with no detail (as gen/planet bakes it)
// Both carved by the world's drainage valleys where its map is bound (`carve` 1; PlanetDrainage solves its
// map from the uncarved ground, `carve` 0).
//   z  the terrain's variation (as baked)
//   w  how deep a lake's water stands over it (`h`; below 0: none); on a lava world without its map, how active its
//      ground is (0..1), by which its lava springs from it
// A texel's direction is the bake's for the same place on the face: over the whole face (`rect` 0, 0,
// 1, 1) at the bake's size, with no detail, a texel holds the baked texel's height exactly.

#group 2
layout(std140) uniform Params {
  vec4 faceLook;  // xyz: the face's look (as TexGen.Cube's)
  vec4 faceUp;    // xyz: its up
  vec4 rect;      // the patch over the face's uv (0..1): xy its corner, zw its size
  float foot;     // the footprint (radians over the surface) the heights are for
  float seed;     // the planet's surface (`PlanetSurface`)
  float ocean;
  float craters;
  float maria;
  float volcanoes;
  float dunes;
  float lowlands;
  float earthRadii; // its radius in Earth radii (its detail's sizes in metres, `PlanetSurface.size`)
  float lava;     // how much of its lava shows
  float carve;    // 1: carve the drainage's valleys (`drainage`), 0: the ground as it stands
  float texels;   // the patch's texels a side
};

#group 3
uniform sampler2D drainage;  // each drainage cell's channel (PlanetChannelMap; include/planet_channels)

#include planet_channels

// The direction at `f` over the face (its uv), as include/texcube's `cubeMapDir`.
vec3 faceDir(vec2 f) {
  f = 2.0 * f - vec2(1.0, 1.0);
  vec3 right = normalize(cross(faceUp.xyz, faceLook.xyz));
  return normalize(faceLook.xyz + f.x * right - f.y * faceUp.xyz);
}

void main() {
  vec3 p = faceDir(rect.xy + planetTexel(uv, texels) * rect.zw);
  PlanetSurface s = PlanetSurface(seed, ocean, craters, maria, volcanoes, dunes, lowlands, earthRadii,
                                  lava);
  vec3 base = planetBaseHeight(p, s);
  float plain;
  ChannelLake lake;
  ChannelRiver river;
  base.x = planetChanneled(base.x, planetPoint(p), carve, plain, lake, river);
  float h = channelRimDetail(base.x, (1.0 - plain) * planetDetail(p, base.x, foot, s), lake, plain);
  h = channelPlaya(h, lake);
  base.x = channelPlaya(base.x, lake);
  LavaPlace molten = planetLava(planetPoint(p), s);
  h = lavaGround(h, base.x, molten);
  base.x = lavaGround(base.x, base.x, molten);
  // Its lake's water over it (`h`; below 0: none).
  outColor = vec4(h, base.x, base.z, s.lava > 0.0 && carve <= 0.0 ? molten.activity : channelLakeDepth(h, lake));
}
