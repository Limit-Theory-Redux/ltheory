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
  vec4 fog = texture(texFog, uv);
  if (depth > 0.0 && depth < 0.5 * farPlane) {
    c = mix(spaceBackdropHaze(normalize(worldDir)), c, fog.a);
  }
  c += fog.rgb;

  c += ambientLighting;

  outColor = vec4(c, 1.0);
}
