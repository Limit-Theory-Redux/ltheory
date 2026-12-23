#include fragment
#include deferred
#include gamma


in vec3 worldOrigin;
in vec3 worldDir;

#group 3
uniform sampler2D texAlbedo;
uniform sampler2D texDepth;
uniform sampler2D texLighting;

const float ambientLightingScale = 1;

void main() {
  vec3 albedo = texture(texAlbedo, uv).xyz;
  vec4 lighting = texture(texLighting, uv);
  vec3 light = lighting.xyz;
  float shadeMask = clamp(lighting.a, 0.0, 1.0);
  float depth = texture(texDepth, uv).x;

  vec3 c = albedo * light;

  if (shadeMask > 0.0) {
    vec3 ambientColor = vec3(0.0025, 0.0025, 0.0025) * ambientLightingScale;
    vec3 ambientLighting = ambientColor * albedo;

    float fog = 1.0 - exp(-depth / 7000.0);
    float fogScale = 0.0675;

    fog *= fogScale * shadeMask;

    float maxLod = log2(max(float(textureSize(irMap, 0).x), 1.0));
    vec3 bg = linear(textureLod(irMap, worldDir, maxLod * ((3.0 + 6.0 * (1.0 - fog)) / 11.0)).xyz);
    c = mix(c, bg, fog);

    c += ambientLighting * shadeMask;
  }

  outColor = vec4(c, 1.0);
}
