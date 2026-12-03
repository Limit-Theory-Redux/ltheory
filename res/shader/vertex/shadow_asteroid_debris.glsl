/* -- Asteroid debris as star shadow casters ----------------------------------------
   `vertex/wvp_asteroid_debris` drawn into a cascade of the star's shadow map
   (paired with fragment/light/shadow_depth): the same rocks, in the
   cascade's orthographic projection (include/star_shadow).
----------------------------------------------------------------------------- */

#include vertex
#include star_shadow
#include asteroid_debris

layout(location = 10) in uint instanceIndex;

out float shadowDepth;

void main() {
  VS_BEGIN
  vec3 wp, wn, centre;
  float s, jitter;
  dbRockVertex(instanceIndex, vertex_position, vertex_normal, wp, wn, centre, s, jitter);
  pos = wp;
  normal = vec3(0.0);
  flogz = 1.0;
  if (s <= 0.0) {
    shadowDepth = 0.0;
    gl_Position = vec4(0.0, 0.0, -2.0, 1.0);
    return;
  }
  vec3 ls = shadowLightSpace(wp, shadowR.xyz, shadowU.xyz, shadowF.xyz);
  vec2 xy = (ls.xy - vec2(shadowR.w, shadowU.w)) / shadowExtent.x;
  shadowDepth = ls.z;
  gl_Position = vec4(xy, clamp(0.5 + 0.5 * ls.z / shadowF.w, 0.0, 1.0), 1.0);
}
