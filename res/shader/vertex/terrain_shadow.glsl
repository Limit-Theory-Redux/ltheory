/* -- A planet's terrain patch into the star's shadow map -----------------------------
   One patch of the terrain (`PlanetTerrain`) into one cascade of the star's shadow atlas
   (RenderCoreSystem:starShadows sets the cascade's viewport), placed as vertex/terrain places it, morph
   and skirt alike, so its shadow falls where its ground is. Orthographic along the star's light as
   vertex/shadow: x, y across it within the cascade's half extent, depth along it.

   The DrawBlock is vertex/terrain's (drawUser the patch, mWorld the planet's), with the cascade's frame in
   mWorldIT's columns:
     [0] xyz R, w the cascade's centre along R
     [1] xyz U, w the cascade's centre along U
     [2] xyz F (toward the scene), w the depth range (world units, +-)
     [3] x   the cascade's half extent (world units)
----------------------------------------------------------------------------- */

#include vertex_scene
#include terrain_place
#include star_shadow

out float shadowDepth;

void main() {
  VS_BEGIN
  ivec2 ij = ivec2(vertex_uv + 0.5);
  mat3 toWorld = mat3(mWorld);
  vec3 centre = drawUser[3].xyz;
  vec3 coarse = coarseAt(ij);
  float dist = length(centre + toWorld * coarse);
  float morph = saturate((dist - drawUser[2].z) / max(drawUser[2].w - drawUser[2].z, 1e-9));
  vec3 dir, fine, unused;
  offsetAt(ij, dir);
  groundAt(ij, fine, unused);
  vec3 local = mix(fine, coarse, morph);
  if (vertex_normal.x > 0.5) local -= dir * drawUser[1].w;
  vec3 wp = centre + toWorld * local;

  vec4 R = mWorldIT[0], U = mWorldIT[1], F = mWorldIT[2];
  vec3 ls = shadowLightSpace(wp, R.xyz, U.xyz, F.xyz);
  vec2 xy = (ls.xy - vec2(R.w, U.w)) / mWorldIT[3].x;
  shadowDepth = ls.z;
  pos = wp;
  normal = vec3(0.0);
  flogz = 1.0;
  gl_Position = vec4(xy, clamp(0.5 + 0.5 * ls.z / F.w, 0.0, 1.0), 1.0);
}
