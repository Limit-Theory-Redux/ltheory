#include fragment
#include space_fog

/* -- A discharge's light on a storm's gas, over the picture -------------------------------
   Adds light/fog_strike's light, upsampled as the composite upsamples the fog's detail: a
   joint bilateral upsample over the 4x4 texels round the pixel, weighted by distance and by
   how close the depth each was marched to is to this pixel's.
----------------------------------------------------------------------------- */

#group 3
uniform sampler2D texDepth;
uniform sampler2D texStrike;   // light/fog_strike

void main() {
  float dc = fogDepthOf(texture(texDepth, uv).x);
  vec2 size = vec2(textureSize(texStrike, 0));
  ivec2 dsize = textureSize(texDepth, 0);
  vec2 fp = uv * size - 0.5;
  ivec2 f0 = ivec2(floor(fp));
  vec2 ff = fp - vec2(f0);
  vec3 light = vec3(0.0);
  float wsum = 0.0;
  for (int y = -1; y <= 2; y++) {
    for (int x = -1; x <= 2; x++) {
      ivec2 f = clamp(f0 + ivec2(x, y), ivec2(0), ivec2(size) - 1);
      vec2 away = abs(vec2(float(x), float(y)) - ff);
      float ws = max(0.0, 1.0 - 0.5 * away.x) * max(0.0, 1.0 - 0.5 * away.y);
      float dt = fogDepthOf(texelFetch(texDepth, fogDepthPixel((vec2(f) + 0.5) / size, dsize), 0).x);
      float w = ws / (1.0 + 64.0 * abs(dt - dc) / min(dt, dc)) + 1e-6 * ws;
      light += w * texelFetch(texStrike, f, 0).rgb;
      wsum += w;
    }
  }
  outColor = vec4(light / max(wsum, 1e-8), 1.0);
}
