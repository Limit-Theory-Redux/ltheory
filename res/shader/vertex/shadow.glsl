/* -- Star shadow casters --------------------------------------------------------
   A caster mesh into one cascade of the star's shadow atlas (the pass sets the
   cascade's viewport). Orthographic along the star's light: x, y across it
   within the cascade's half extent, depth along it within +-depthRange.
   The per-draw values (drawUser) carry the frame:
     [0].xyz R, [0].w the cascade centre along R
     [1].xyz U, [1].w the cascade centre along U
     [2].xyz F (toward the scene), [2].w the depth range (world units, +-)
     [3].x   the cascade's half extent (world units)
     [4]     a plane that cuts the caster (a ship on its way through an opening): xyz its
             normal, w its distance along it; 0: none. What is past it is pressed flat
             onto it, so it adds nothing to the shadow of what is in front
----------------------------------------------------------------------------- */

#include vertex_scene
#include star_shadow

out float shadowDepth;

void main() {
  VS_BEGIN
  vec3 wp = (mWorld * vec4(vertex_position, 1.0)).xyz;
  wp -= drawUser[4].xyz * min(dot(wp, drawUser[4].xyz) - drawUser[4].w, 0.0);
  vec3 ls = shadowLightSpace(wp, drawUser[0].xyz, drawUser[1].xyz, drawUser[2].xyz);
  vec2 xy = (ls.xy - vec2(drawUser[0].w, drawUser[1].w)) / drawUser[3].x;
  float range = drawUser[2].w;
  shadowDepth = ls.z;
  pos = wp;
  normal = vec3(0.0);
  gl_Position = vec4(xy, clamp(0.5 + 0.5 * ls.z / range, 0.0, 1.0), 1.0);
}
