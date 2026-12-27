/* -- A planet's terrain, into the scene ---------------------------------------------------
   The ground's picture (material/planet_terrain_kept) at its own depth, before anything else of the scene covers it or
   stands behind it.
----------------------------------------------------------------------------- */

#include fragment
#include deferred

in vec3 worldDir;

#include draw_block
#group 3
uniform sampler2D terrainSeen;  // material/planet_terrain_seen's
uniform sampler2D ground;       // material/planet_terrain_kept's
uniform sampler2D groundMore;

void main() {
  ivec2 px = ivec2(gl_FragCoord.xy);
  vec2 seen = texelFetch(terrainSeen, px, 0).xy;
  float row = floor(seen.x + 0.5);
  if (seen.x < 0.5 || row < drawScale.z || row >= drawScale.w) discard;
  vec3 ray = normalize(worldDir) * seen.y;
  vec4 more = texelFetch(groundMore, px, 0);
  setAlbedo(texelFetch(ground, px, 0).xyz);
  setAlpha(1.0);
  outGBuffer1.xy = more.xy;
  setGroundWhite(unpackGroundWhite(more.z));
  setMaterial(Material_NoShade);
  outGBuffer2 = vec4(seen.y, 0.0, 0.0, 0.0);
  gl_FragDepth = sceneDepthAt(-(mView * vec4(eye + ray, 1.0)).z);
}
