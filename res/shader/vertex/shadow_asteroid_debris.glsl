/* -- Asteroid debris as star shadow casters ----------------------------------------
   `vertex/wvp_asteroid_debris` drawn into a cascade of the star's shadow map
   (paired with fragment/light/shadow_depth): the same placed rocks, in the
   cascade's orthographic projection (include/star_shadow).
----------------------------------------------------------------------------- */

#include vertex
#include star_shadow
#include asteroid_debris

// Group 2: the placement textures, beside the DebrisParams block
#group 2
uniform sampler2D placeA;  // per slot two texels: centre and size, then squash and tint
uniform sampler2D placeB;  // turn (quaternion), in the first

layout(location = 10) in uint instanceIndex;

out float shadowDepth;

void main() {
  VS_BEGIN
  ivec2 at = ivec2(2 * int(instanceIndex), int(fadeParams.w) - 1);
  vec4 c0 = texelFetch(placeA, at, 0);
  pos = vec3(0.0);
  normal = vec3(0.0);
  flogz = 1.0;
  if (c0.w <= 0.0) {
    shadowDepth = 0.0;
    gl_Position = vec4(0.0, 0.0, -2.0, 1.0);
    return;
  }
  vec3 wp, wn;
  dbPlacedVertex(c0, texelFetch(placeB, at, 0), texelFetch(placeA, at + ivec2(1, 0), 0), vertex_position, vertex_normal, wp, wn);
  pos = wp;
  vec3 ls = shadowLightSpace(wp, shadowR.xyz, shadowU.xyz, shadowF.xyz);
  vec2 xy = (ls.xy - vec2(shadowR.w, shadowU.w)) / shadowExtent.x;
  shadowDepth = ls.z;
  gl_Position = vec4(xy, clamp(0.5 + 0.5 * ls.z / shadowF.w, 0.0, 1.0), 1.0);
}
