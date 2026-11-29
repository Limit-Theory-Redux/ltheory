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

const float ambientLightingScale = 1;

void main() {
  vec3 albedo = texture(texAlbedo, uv).xyz;
  vec3 light = texture(texLighting, uv).xyz;
  float depth = texture(texDepth, uv).x;

  vec3 c = albedo * light;

  vec3 ambientColor = vec3(0.0025, 0.0025, 0.0025) * ambientLightingScale;
  vec3 ambientLighting = ambientColor * albedo;

  // Space fog: things sink into the hazy backdrop with distance; the backdrop
  // (drawn on the far plane) is seen through the haze; empty pixels stay black.
  vec3 V = normalize(worldDir);
  if (depth >= 0.5 * farPlane) {
    c = spaceSky(c, V);
  } else if (depth > 0.0) {
    c = spaceFog(c, V, depth);
  }

  c += ambientLighting;

  outColor = vec4(c, 1.0);
}
