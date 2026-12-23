#include fragment
#include space_fog
#include cloud_screen

/* -- The marched clouds over the ground and what stands on it ---------------------------
   Each pixel that something was drawn in takes the clouds before it from the texels round it (light/clouds), each
   weighted by how near it lies and how close the depth it was marched to is to the pixel's, so a ship or a ridge
   keeps its edge against them. The sky's pixels take theirs in the air's shell (material/atmosphere). Its light,
   then its cover (pre-multiplied alpha).
----------------------------------------------------------------------------- */

#group 3
uniform sampler2D texDepth;
uniform sampler2D texClouds;

void main() {
  ivec2 dsize = textureSize(texDepth, 0);
  float depth = texelFetch(texDepth, fogDepthPixel(uv, dsize), 0).x;
  if (depth <= 0.0 || depth >= 0.5 * farPlane) discard;
  ivec2 size = textureSize(texClouds, 0);
  vec2 at = uv * vec2(size) - 0.5;
  ivec2 first = ivec2(floor(at));
  vec2 f = at - vec2(first);
  vec4 sum = vec4(0.0);
  float all = 0.0;
  for (int k = 0; k < 4; ++k) {
    ivec2 o = ivec2(k & 1, k >> 1);
    ivec2 px = clamp(first + o, ivec2(0), size - 1);
    float there = fogDepthOf(texelFetch(texDepth, fogDepthPixel((vec2(px) + 0.5) / vec2(size), dsize), 0).x);
    float w = (o.x == 1 ? f.x : 1.0 - f.x) * (o.y == 1 ? f.y : 1.0 - f.y) + 1e-3;
    w /= 1.0 + 64.0 * abs(there - depth) / min(there, depth);
    sum += w * cloudTexel(texelFetch(texClouds, px, 0));
    all += w;
  }
  sum /= all;
  outColor = vec4(sum.rgb, 1.0 - sum.a);
}
