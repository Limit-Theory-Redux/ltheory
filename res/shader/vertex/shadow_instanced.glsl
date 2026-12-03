/* -- Star shadow casters, instanced (asteroid belts and rings) ------------------
   `vertex/shadow` for the texture-fetch instanced rocks: the instance's
   transform comes from the static data texture by index, the projection is
   the star's orthographic cascade (see `include/star_shadow.glsl`). Two
   layouts (shadowExtent.y texels per rock): 4 as `wvp_instanced_tex`'s, or 5
   as `wvp_instanced_asteroid`'s, whose fifth texel turns the rock about its
   own axis by spinClock (shadowExtent.z), as that shader does.
----------------------------------------------------------------------------- */

#include vertex
#include star_shadow

// Group 2: the per-draw block (`pass:alloc`) and the instance data texture.
#group 2
layout(std140) uniform ShadowInstanceParams {
  vec4 originRelEye;  // xyz: the belt's origin relative to the eye
  vec4 shadowR;       // xyz: across the light, w: the cascade centre along it
  vec4 shadowU;       // xyz: the other axis, w: the cascade centre along it
  vec4 shadowF;       // xyz: along the light, w: the depth range (+-)
  vec4 shadowExtent;  // x: the cascade's half extent, y: texels per rock (4 or 5), z: the spin clock (5)
};
uniform sampler2D instanceDataTex;

layout(location = 10) in uint instanceIndex;

out float shadowDepth;

void main() {
  VS_BEGIN
  int stride = int(shadowExtent.y + 0.5);
  int t = int(instanceIndex) * stride;
  int W = textureSize(instanceDataTex, 0).x;
  ivec2 base = ivec2(t % W, t / W);
  mat3 rs = mat3(
    texelFetch(instanceDataTex, base, 0).xyz,
    texelFetch(instanceDataTex, base + ivec2(1, 0), 0).xyz,
    texelFetch(instanceDataTex, base + ivec2(2, 0), 0).xyz
  );
  vec3 vp = vertex_position;
  if (stride == 5) {
    // Self-rotation about the rock's own axis (Rodrigues), as wvp_instanced_asteroid
    vec4 spin = texelFetch(instanceDataTex, base + ivec2(4, 0), 0);
    float ang = spin.w * shadowExtent.z;
    float cs = cos(ang), sn = sin(ang);
    vec3 k = spin.xyz;
    vp = vp * cs + cross(k, vp) * sn + k * dot(k, vp) * (1.0 - cs);
  }
  vec3 wp = rs * vp + (texelFetch(instanceDataTex, base + ivec2(3, 0), 0).xyz + originRelEye.xyz);
  vec3 ls = shadowLightSpace(wp, shadowR.xyz, shadowU.xyz, shadowF.xyz);
  vec2 xy = (ls.xy - vec2(shadowR.w, shadowU.w)) / shadowExtent.x;
  shadowDepth = ls.z;
  pos = wp;
  normal = vec3(0.0);
  flogz = 1.0;
  gl_Position = vec4(xy, clamp(0.5 + 0.5 * ls.z / shadowF.w, 0.0, 1.0), 1.0);
}
