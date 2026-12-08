#ifndef include_ssao_upsample
#define include_ssao_upsample

/* -- Ambient occlusion, upsampled ------------------------------------------------
   The quarter-res ambient occlusion (light/ssao) at this pixel: a joint
   bilateral upsample over the 4x4 AO texels round it, each weighted by its
   distance and by how close the depth it was computed for (fogDepthPixel) is to
   this pixel's, as the composite upsamples the fog.

   Usage: #include ssao_upsample after declaring `texDepth` (linear depth) and
   `texAO` (light/ssao's output) and including space_fog.
     ambientOcclusion(uv, depth)   the share of the sky seen, 0..1
----------------------------------------------------------------------------- */

float ambientOcclusion(vec2 uvp, float depth) {
  vec2 asize = vec2(textureSize(texAO, 0));
  ivec2 dsize = textureSize(texDepth, 0);
  vec2 fp = uvp * asize - 0.5;
  ivec2 f0 = ivec2(floor(fp));
  vec2 ff = fp - vec2(f0);
  float dc = fogDepthOf(depth);
  float ao = 0.0, wsum = 0.0;
  for (int y = -1; y <= 2; y++) {
    for (int x = -1; x <= 2; x++) {
      ivec2 f = clamp(f0 + ivec2(x, y), ivec2(0), ivec2(asize) - 1);
      vec2 dxy = vec2(float(x), float(y)) - ff;
      float ws = max(0.0, 1.0 - 0.5 * abs(dxy.x)) * max(0.0, 1.0 - 0.5 * abs(dxy.y));
      float dt = fogDepthOf(texelFetch(texDepth, fogDepthPixel((vec2(f) + 0.5) / asize, dsize), 0).x);
      float wd = 1.0 / (1.0 + 64.0 * abs(dt - dc) / min(dt, dc));
      float w = ws * wd + 1e-6 * ws;
      ao += w * texelFetch(texAO, f, 0).x;
      wsum += w;
    }
  }
  return ao / max(wsum, 1e-8);
}

#endif
