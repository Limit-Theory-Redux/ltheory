#include fragment
#include deferred
#include gamma
#include space_fog


in vec3 worldOrigin;
in vec3 worldDir;

#group 3
uniform sampler2D texAlbedo;
uniform sampler2D texDepth;
uniform sampler2D texLighting;
uniform sampler2D texFog;       // light/volfog: rgb scattered light, a transmittance

const float ambientLightingScale = 1;

void main() {
  vec3 albedo = texture(texAlbedo, uv).xyz;
  vec3 light = texture(texLighting, uv).xyz;
  float depth = texture(texDepth, uv).x;

  vec3 c = albedo * light;

  vec3 ambientColor = vec3(0.0025, 0.0025, 0.0025) * ambientLightingScale;
  vec3 ambientLighting = ambientColor * albedo;

  // Through the space fog: a surface fades toward the blurred backdrop behind
  // it by the fog's transmittance; the backdrop stays as it is. Both get the
  // sun's glow in the medium.
  // The fog is at a quarter resolution with a per-texel jitter: a joint
  // bilateral upsample over the 4x4 fog texels round this pixel, each weighted
  // by its distance (a soft tent, which also smooths the jitter) and by how
  // close the depth it was computed for (fogDepthPixel) is to this pixel's, so
  // a silhouette takes neither the fog of what lies behind it nor lends its
  // own to the backdrop round it.
  vec2 fsize = vec2(textureSize(texFog, 0));
  ivec2 dsize = textureSize(texDepth, 0);
  vec2 fp = uv * fsize - 0.5;
  ivec2 f0 = ivec2(floor(fp));
  vec2 ff = fp - vec2(f0);
  float dc = depth <= 0.0 ? farPlane : min(depth, farPlane);
  vec4 fog = vec4(0.0);
  float wsum = 0.0;
  for (int y = -1; y <= 2; y++) {
    for (int x = -1; x <= 2; x++) {
      ivec2 f = clamp(f0 + ivec2(x, y), ivec2(0), ivec2(fsize) - 1);
      vec2 dxy = vec2(float(x), float(y)) - ff;
      float ws = max(0.0, 1.0 - 0.5 * abs(dxy.x)) * max(0.0, 1.0 - 0.5 * abs(dxy.y));
      float dt = fogDepthOf(texelFetch(texDepth, fogDepthPixel((vec2(f) + 0.5) / fsize, dsize), 0).x);
      float wd = 1.0 / (1.0 + 64.0 * abs(dt - dc) / min(dt, dc));
      float w = ws * wd + 1e-6 * ws;
      fog += w * texelFetch(texFog, f, 0);
      wsum += w;
    }
  }
  fog /= max(wsum, 1e-8);
  // The backdrop gets the sky's veil of haze first (the fog's a is only the
  // local clouds' there). Then everything is seen through the medium:
  // dimmed by it, plus what it adds (light/volfog folds the haze's colour,
  // its glow and the clouds' light into fog.rgb).
  bool surface = depth > 0.0 && depth < 0.5 * farPlane;
  if (!surface && depth > 0.0) c = mix(c, spaceBackdropHaze(normalize(worldDir)), spaceSkyHaze);
  c = c * fog.a + fog.rgb;

  // A mild saturation grade: the scene in the nebula's colour, deeper.
  float lumC = dot(c, vec3(0.2126, 0.7152, 0.0722));
  c = max(mix(vec3(lumC), c, 1.25), vec3(0.0));

  c += ambientLighting;

  outColor = vec4(c, 1.0);
}
