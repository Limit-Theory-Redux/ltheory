/* -- Instanced World-View-Projection via texture-fetch (asteroids) ----------
   Texture-fetch instancing variant (GL 3.3): per-instance attribute is a
   u32 INDEX (location 10) into a static data texture. The texture holds
   4 RGBA32F texels per asteroid, laid out as W x H (W = 4096, multiple of
   4 so an asteroid's texels never straddle a row):
     texel i*4+0: rotScale column 0
     texel i*4+1: rotScale column 1
     texel i*4+2: rotScale column 2
     texel i*4+3: xyz = world position (belt-relative), w = scale
   and in the rotScale texels' spare w: spin (rad/s), phase (0..2pi) and
   drift amplitude (game units), for a slow tumble and a back-and-forth
   drift. AsteroidBeltRenderer.motionAt does the same sums for the rocks
   made real near the ship, so a rock does not jump when it changes over.
   Each instance arrives as its index (location 10) and its position
   relative to the eye (location 11), which the producer subtracts in f64
   (engine/lib/phx/src/render/instance_field.rs): 16 bytes an instance
   instead of an 84-byte InstanceData - the key to 100k+ asteroids.
   Maps 1:1 to a storage buffer under wgpu.
----------------------------------------------------------------------------- */

#include vertex


// Group 2: the per-draw block (`pass:alloc`) and the instance data texture.
#group 2
layout(std140) uniform InstanceParams {
  vec3 originRelEye;
  float time;  // seconds, for the tumble and drift
};
uniform sampler2D instanceDataTex;

layout(location = 10) in uint instanceIndex;
layout(location = 11) in vec3 instanceRelEye;

out vec3 objPos;
out float vertScale;
flat out float vertFade;
flat out float vertSeed;
flat out vec3 vertTint;

/* `v` turned by `angle` about the unit `axis` (Rodrigues). */
vec3 rotateAbout(vec3 v, vec3 axis, float angle) {
  float c = cos(angle), s = sin(angle);
  return v * c + cross(axis, v) * s + axis * dot(axis, v) * (1.0 - c);
}

void main() {
  VS_BEGIN
  uint code = instanceIndex >> 24u;
  vertFade = code == 0u ? 0.0 : (code < 128u ? float(code) / 128.0 : -float(code - 128u) / 128.0);
  int t = int(instanceIndex & 0xFFFFFFu) * 4;
  int W = textureSize(instanceDataTex, 0).x;
  ivec2 base = ivec2(t % W, t / W);
  vec4 c0 = texelFetch(instanceDataTex, base, 0);
  vec4 c1 = texelFetch(instanceDataTex, base + ivec2(1, 0), 0);
  vec4 c2 = texelFetch(instanceDataTex, base + ivec2(2, 0), 0);
  mat3 rs = mat3(c0.xyz, c1.xyz, c2.xyz);
  vec4 posScale = texelFetch(instanceDataTex, base + ivec2(3, 0), 0);

  /* Unpack per-asteroid mineral tint (0..2) and non-uniform shape proportions
     (0.25..2.5) from posScale.xyz (each float holds two 10-bit integers:
     hi * 1024 + lo, exact in float32 since 1024^2 < 2^24). */
  vec3 hi = floor(posScale.xyz / 1024.0);
  vec3 lo = posScale.xyz - hi * 1024.0;
  vec3 tint = (hi / 1023.0) * 2.0;
  vec3 shape = vec3(0.25) + (lo / 1023.0) * 2.25;
  if (dot(tint, tint) < 0.0001) {
    tint = vec3(1.0);
    shape = vec3(1.0);
  }

  /* Apply non-uniform shape in local mesh space BEFORE tumble so proportions
     stay rigid as the rock rotates, with exact inverse-transpose normals. */
  vec3 shapedPos = vertex_position * shape;
  vec3 shapedNorm = normalize(vertex_normal / shape);

  /* Tumble about an axis of its own, and drift to and fro along it */
  float spin = c0.w, phase = c1.w, drift = c2.w;
  vec3 axis = normalize(vec3(sin(phase * 1.7 + 0.3), cos(phase * 2.3), sin(phase * 3.1 + 1.1)));
  float angle = spin * time;
  vec3 vp = rotateAbout(shapedPos, axis, angle);
  float driftRate = 0.1 + 0.2 * phase / 6.2831853;
  vec3 offset = axis * drift * sin(time * driftRate + phase);

  normal = normalize(rs * rotateAbout(shapedNorm, axis, angle));
  /* Its place relative to the eye comes worked out in double precision:
     a belt round a star is ~1e7 units out, where a float steps by a whole
     unit, so adding the belt's offset from the eye to the rock's place in
     the belt (both that large) here made near rocks jump in those steps as
     the camera moved. (originRelEye is no longer used for the position.) */
  vec3 wp = rs * vp + (instanceRelEye + offset);
  pos = wp;
  objPos = shapedPos;
  vertScale = posScale.w;
  vertSeed = phase / 6.2831853;
  vertTint = tint;
  gl_Position = mProj * (mView * vec4(wp, 1.0));
  VS_END
}
