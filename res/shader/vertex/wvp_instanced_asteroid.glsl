/* -- Instanced procedural asteroids (texture-fetch) ---------------------------
   `wvp_instanced_tex` for the procedural belt, with 5 RGBA32F texels per rock
   (AsteroidBeltRenderer buildStaticTex): rotScale columns at spin time 0, then
   position + scale, then the spin axis (the rock's axes) and rate. The rock is
   turned by rate * spinClock about its axis before rotScale: the same rotation
   AsteroidSpinSystem gives it once it is an entity (spinClock wraps at a cycle
   every period divides). texel 0's w is its tint jitter (-1..1), texel 1's w
   its ore (AsteroidOre look index + 1, 0 none), texel 2's w its richness. The
   draw's variant surface (`surfA..C`) goes on to the fragment stage.
----------------------------------------------------------------------------- */

#include vertex

// Group 2: the per-draw block (`pass:alloc`) and the instance data texture.
#group 2
layout(std140) uniform InstanceParams {
  vec3 originRelEye;
  vec4 spinClock;   // x seconds into the spin cycle
  vec4 surfA;
  vec4 surfB;
  vec4 surfC;
  vec4 veinXform;   // the variant's mesh in its vein volume: xyz centre, w scale
};
uniform sampler2D instanceDataTex;

layout(location = 10) in uint instanceIndex;

out vec3 objPos;
out float vertScale;
out float vertJitter;
out vec2 vertOre;
out vec4 vSurfA;
out vec4 vSurfB;
out vec4 vSurfC;
out vec4 vVeinXform;

void main() {
  VS_BEGIN
  int t = int(instanceIndex) * 5;
  int W = textureSize(instanceDataTex, 0).x;
  ivec2 base = ivec2(t % W, t / W);
  vec4 c0 = texelFetch(instanceDataTex, base, 0);
  vec4 c1 = texelFetch(instanceDataTex, base + ivec2(1, 0), 0);
  vec4 c2 = texelFetch(instanceDataTex, base + ivec2(2, 0), 0);
  mat3 rs = mat3(c0.xyz, c1.xyz, c2.xyz);
  vec4 posScale = texelFetch(instanceDataTex, base + ivec2(3, 0), 0);
  vec4 spin = texelFetch(instanceDataTex, base + ivec2(4, 0), 0);

  // Self-rotation about the rock's own axis (Rodrigues)
  float ang = spin.w * spinClock.x;
  float cs = cos(ang), sn = sin(ang);
  vec3 k = spin.xyz;
  vec3 vp = vertex_position * cs + cross(k, vertex_position) * sn + k * dot(k, vertex_position) * (1.0 - cs);
  vec3 vn = vertex_normal * cs + cross(k, vertex_normal) * sn + k * dot(k, vertex_normal) * (1.0 - cs);

  normal = normalize(rs * vn);
  // originRelEye is (belt origin - eye) subtracted on the CPU in double precision
  vec3 wp = rs * vp + (posScale.xyz + originRelEye);
  pos = wp;
  objPos = vertex_position;
  vertScale = posScale.w;
  vertJitter = c0.w;
  vertOre = vec2(c1.w, c2.w);
  vSurfA = surfA;
  vSurfB = surfB;
  vSurfC = surfC;
  vVeinXform = veinXform;
  gl_Position = mProj * (mView * vec4(wp, 1.0));
  VS_END
}
