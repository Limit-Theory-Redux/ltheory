/* -- Loose rocks into the star's shadow map -----------------------------------
   The rocks of a planet's terrain patch (`TerrainRocks`) into one cascade of the star's shadow atlas, placed as
   vertex/terrain_rock places them (include/terrain_rock). The cascade's frame lies in mWorldIT's columns, as
   vertex/terrain_shadow has it.
----------------------------------------------------------------------------- */

#include vertex_scene
#include terrain_rock
#include star_shadow

out float shadowDepth;

void main() {
  VS_BEGIN
  RockVertex v;
  normal = vec3(0.0);
  flogz = 1.0;
  shadowDepth = 0.0;
  if (rockVertex(v)) {
    vec4 R = mWorldIT[0], U = mWorldIT[1], F = mWorldIT[2];
    vec3 ls = shadowLightSpace(v.world, R.xyz, U.xyz, F.xyz);
    shadowDepth = ls.z;
    pos = v.world;
    gl_Position = vec4((ls.xy - vec2(R.w, U.w)) / mWorldIT[3].x, clamp(0.5 + 0.5 * ls.z / F.w, 0.0, 1.0), 1.0);
  } else {
    pos = vec3(0.0);
    gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
  }
}
