#include fragment
#include space_fog

/* -- The travel drive's gas over the picture ---------------------------------------
   The drive trails near the eye and the ships' gas (light/travel_volume, each
   marched at its own share of the resolution), put over the picture in one
   pass: first the trails, which lie behind the ships that left them, then the
   ships' gas. The ships' gas is upsampled as the composite upsamples the fog (a
   joint bilateral upsample over the 4x4 texels round it, weighted by distance
   and by how close the depth each was marched to is to this pixel's), so it
   stays sharp against the hulls; the trails are soft gas with no edges to keep,
   so four filtered reads in a tent do. Through each, what lies behind fades by its
   transmittance and its light is added.
----------------------------------------------------------------------------- */

#group 3
uniform sampler2D texScene;
uniform sampler2D texDepth;
uniform sampler2D texGas;
uniform sampler2D texTrails;

void main() {
  vec3 c = texture(texScene, uv).xyz;
  // Four filtered reads half a texel off each way: a tent over the 4x4 texels round it, which
  // evens out the jitter of the trails' steps (their target is coarse, its texels large here).
  vec2 tt = 0.5 / vec2(textureSize(texTrails, 0));
  vec4 trails = 0.25 * (texture(texTrails, uv + vec2(-tt.x, -tt.y)) + texture(texTrails, uv + vec2(tt.x, -tt.y))
                      + texture(texTrails, uv + vec2(-tt.x, tt.y)) + texture(texTrails, uv + vec2(tt.x, tt.y)));
  c = c * trails.a + trails.rgb;

  float depth = texture(texDepth, uv).x;
  vec2 ssize = vec2(textureSize(texGas, 0));
  ivec2 dsize = textureSize(texDepth, 0);
  vec2 fp = uv * ssize - 0.5;
  ivec2 f0 = ivec2(floor(fp));
  vec2 ff = fp - vec2(f0);
  float dc = fogDepthOf(depth);
  vec4 gas = vec4(0.0);
  float wsum = 0.0;
  for (int y = -1; y <= 2; y++) {
    for (int x = -1; x <= 2; x++) {
      ivec2 f = clamp(f0 + ivec2(x, y), ivec2(0), ivec2(ssize) - 1);
      vec2 dxy = vec2(float(x), float(y)) - ff;
      float ws = max(0.0, 1.0 - 0.5 * abs(dxy.x)) * max(0.0, 1.0 - 0.5 * abs(dxy.y));
      float dt = fogDepthOf(texelFetch(texDepth, fogDepthPixel((vec2(f) + 0.5) / ssize, dsize), 0).x);
      float wd = 1.0 / (1.0 + 64.0 * abs(dt - dc) / min(dt, dc));
      float w = ws * wd + 1e-6 * ws;
      gas += w * texelFetch(texGas, f, 0);
      wsum += w;
    }
  }
  gas /= max(wsum, 1e-8);
  outColor = vec4(c * gas.a + gas.rgb, 1.0);
}
