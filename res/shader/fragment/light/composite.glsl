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
  // The fog is at a quarter resolution with a per-pixel jitter: five taps a
  // fog texel apart smooth the jitter, each weighted by how close the depth at
  // the tap is to this pixel's, so a silhouette does not take the fog of what
  // lies behind it (or lend its own to the backdrop round it).
  vec2 ft = 1.0 / vec2(textureSize(texFog, 0));
  vec2 offs[5] = vec2[5](vec2(0.0), vec2(ft.x, ft.y), vec2(-ft.x, ft.y), vec2(ft.x, -ft.y), vec2(-ft.x, -ft.y));
  float dc = min(depth <= 0.0 ? farPlane : depth, farPlane);
  vec4 fog = vec4(0.0);
  float wsum = 0.0;
  for (int i = 0; i < 5; i++) {
    float dt = texture(texDepth, uv + offs[i]).x;
    dt = min(dt <= 0.0 ? farPlane : dt, farPlane);
    float w = (i == 0 ? 0.4 : 0.15) / (1.0 + 16.0 * abs(dt - dc) / max(min(dt, dc), 1.0));
    fog += w * texture(texFog, uv + offs[i]);
    wsum += w;
  }
  fog /= wsum;
  if (depth > 0.0 && depth < 0.5 * farPlane) {
    c = mix(spaceBackdropHaze(normalize(worldDir)), c, fog.a);
  } else if (depth > 0.0) {
    c = mix(c, spaceBackdropHaze(normalize(worldDir)), spaceSkyHaze);
  }
  c += fog.rgb;

  // A mild saturation grade: the scene in the nebula's colour, deeper.
  float lumC = dot(c, vec3(0.2126, 0.7152, 0.0722));
  c = max(mix(vec3(lumC), c, 1.25), vec3(0.0));

  c += ambientLighting;

  outColor = vec4(c, 1.0);
}
