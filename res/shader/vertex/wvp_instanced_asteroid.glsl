/* -- Instanced procedural asteroids (texture-fetch) ---------------------------
   `wvp_instanced_tex` for the procedural belt: the same 4 RGBA32F texels per
   asteroid (rotScale columns, then position + scale), and the draw's variant
   surface (`surfA..C`, see include/asteroid_surface.glsl) passed on to the
   fragment stage. texel 0's w is the rock's own tint jitter (-1..1).
----------------------------------------------------------------------------- */

#include vertex

// Group 2: the per-draw block (`pass:alloc`) and the instance data texture.
#group 2
layout(std140) uniform InstanceParams {
  vec3 originRelEye;
  vec4 surfA;
  vec4 surfB;
  vec4 surfC;
};
uniform sampler2D instanceDataTex;

layout(location = 10) in uint instanceIndex;

out vec3 objPos;
out float vertScale;
out float vertJitter;
out vec4 vSurfA;
out vec4 vSurfB;
out vec4 vSurfC;

void main() {
  VS_BEGIN
  int t = int(instanceIndex) * 4;
  int W = textureSize(instanceDataTex, 0).x;
  ivec2 base = ivec2(t % W, t / W);
  vec4 c0 = texelFetch(instanceDataTex, base, 0);
  mat3 rs = mat3(
    c0.xyz,
    texelFetch(instanceDataTex, base + ivec2(1, 0), 0).xyz,
    texelFetch(instanceDataTex, base + ivec2(2, 0), 0).xyz
  );
  vec4 posScale = texelFetch(instanceDataTex, base + ivec2(3, 0), 0);

  normal = normalize(rs * vertex_normal);
  // originRelEye is (belt origin - eye) subtracted on the CPU in double precision
  vec3 wp = rs * vertex_position + (posScale.xyz + originRelEye);
  pos = wp;
  objPos = vertex_position;
  vertScale = posScale.w;
  vertJitter = c0.w;
  vSurfA = surfA;
  vSurfB = surfB;
  vSurfC = surfC;
  gl_Position = mProj * (mView * vec4(wp, 1.0));
  VS_END
}
