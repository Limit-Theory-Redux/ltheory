#include fragment
#include space_fog

/* -- Ion storms over the picture ------------------------------------------------
   light/storms at this pixel, upsampled as the composite upsamples the fog (a
   joint bilateral upsample over the 4x4 texels round it, weighted by distance
   and by how close the depth each was marched to is to this pixel's), then the
   picture seen through it: what lies behind a storm fades by its transmittance
   and the storm's light is added.
----------------------------------------------------------------------------- */

#group 3
uniform sampler2D texScene;
uniform sampler2D texDepth;
uniform sampler2D texStorm;

void main() {
  vec3 c = texture(texScene, uv).xyz;
  float depth = texture(texDepth, uv).x;
  vec2 ssize = vec2(textureSize(texStorm, 0));
  ivec2 dsize = textureSize(texDepth, 0);
  vec2 fp = uv * ssize - 0.5;
  ivec2 f0 = ivec2(floor(fp));
  vec2 ff = fp - vec2(f0);
  float dc = fogDepthOf(depth);
  vec4 storm = vec4(0.0);
  float wsum = 0.0;
  for (int y = -1; y <= 2; y++) {
    for (int x = -1; x <= 2; x++) {
      ivec2 f = clamp(f0 + ivec2(x, y), ivec2(0), ivec2(ssize) - 1);
      vec2 dxy = vec2(float(x), float(y)) - ff;
      float ws = max(0.0, 1.0 - 0.5 * abs(dxy.x)) * max(0.0, 1.0 - 0.5 * abs(dxy.y));
      float dt = fogDepthOf(texelFetch(texDepth, fogDepthPixel((vec2(f) + 0.5) / ssize, dsize), 0).x);
      float wd = 1.0 / (1.0 + 64.0 * abs(dt - dc) / min(dt, dc));
      float w = ws * wd + 1e-6 * ws;
      storm += w * texelFetch(texStorm, f, 0);
      wsum += w;
    }
  }
  storm /= max(wsum, 1e-8);
  outColor = vec4(c * storm.a + storm.rgb, 1.0);
}
