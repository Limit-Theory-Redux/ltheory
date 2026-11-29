#include fragment
#include deferred
#include gamma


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

  // Seen through the space fog (the backdrop too).
  vec4 fog = texture(texFog, uv);
  c = c * fog.a + fog.rgb;

  c += ambientLighting;

  outColor = vec4(c, 1.0);
}
